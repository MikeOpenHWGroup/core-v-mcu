// Copyright 2026 Eclipse Foundation
//
// This repository and the accompanying materials are made available under
// the terms of the Solderpad-2.1 License which accompanies this
// distribution, and is available at https://solderpad.org/licenses/SHL-2.1/
//
// AI Disclosure: This file was largely AI-generated. The AI-generated
// portions are made available under CC0-1.0 and not subject to the
// repository's license. The human contributor has reviewed and verified
// that the content is correct.
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1 AND CC0-1.0
// Assisted-by: Anthropic Claude Opus 5.5
//
// I2C bus monitor, target device and competing controller.
//
// The target answers one 7-bit and one 10-bit address and holds 256 bytes. The first byte written
// after the address sets the memory pointer, which then increments with every byte. Any other
// address is not acknowledged. The target can stretch the clock: see stretch_percent. Everything
// seen on the bus is logged for the scoreboard.
//
// The ctl_ tasks are a second controller on the same bus, to test arbitration.

interface udma_i2c_if
  import udma_types_pkg::*;
(
  input logic clk,  // sampling clock, much faster than SCL
  input logic rst_n
);
  localparam logic [6:0] TargetAddr = 7'h50;
  localparam logic [9:0] TargetAddr10 = 10'h2A5;
  localparam int unsigned HoldCycles = 5;  // SDA hold time after SCL falls
  // SDA must be stable this long before SCL rises: the I2C minimum for Fast-mode Plus, which is
  // the shortest of the modes.
  localparam realtime MinSetup = 50ns;

  // Open-drain bus: each side can only pull low.
  logic dut_scl_oe, dut_scl_o;
  logic dut_sda_oe, dut_sda_o;
  logic tgt_scl_low = 1'b0;
  logic tgt_sda_low = 1'b0;
  logic ctl_scl_low = 1'b0;
  logic ctl_sda_low = 1'b0;
  wire  scl = ~(dut_scl_oe & ~dut_scl_o) & ~tgt_scl_low & ~ctl_scl_low;
  wire  sda = ~(dut_sda_oe & ~dut_sda_o) & ~tgt_sda_low & ~ctl_sda_low;

  // Clock stretching: how often the target holds SCL low after it falls, and for how many cycles
  // of clk at most
  int unsigned stretch_percent = 0;
  int unsigned stretch_max = 0;
  // The shortest time that SCL may be high within a transfer. The test sets it for the bus speed.
  realtime     min_scl_high = 0;

  logic [7:0] mem [256];
  bus_item_t  observed [$];
  logic       bus_busy = 1'b0;
  bit         fault_read = 1'b0;  // fault injection: corrupt read data on the bus

  logic        scl_q = 1'b1;
  logic        sda_q = 1'b1;
  logic        selected = 1'b0;     // target was addressed
  logic        is_addr = 1'b0;      // current byte is the address byte
  logic        is_read = 1'b0;      // target transmits the current byte
  logic        next_read = 1'b0;    // direction of the following bytes
  logic        ptr_pending = 1'b0;  // next written byte is the memory pointer
  logic        is_addr_low = 1'b0;  // current byte is the low half of a 10-bit address
  logic        selected_10 = 1'b0;  // the 10-bit address was matched since the last STOP
  logic [7:0]  ptr = '0;
  logic [7:0]  shift = '0;
  int unsigned bit_cnt = 0;
  logic        sda_next = 1'b0;
  int unsigned hold_cnt = 0;
  realtime     sda_changed = 0;
  int unsigned setup_errors = 0;
  bit          dut_in_reset = 1'b0;  // a soft reset releases SCL and SDA at the same time
  realtime     scl_rose = 0;
  int unsigned scl_high_errors = 0;
  int unsigned stretch_cnt = 0;
  int unsigned stretches = 0;     // how many times the target has stretched the clock
  int unsigned stretch_bit = 0;   // the bit that the last one delayed: 0 to 7, or 8 for acknowledge
  realtime     stop_time = 0;
  realtime     gap_time = 0;      // from the last STOP to the START that followed it

  // Must be long enough for the target's own SDA change and its setup time.
  localparam int unsigned StretchMin = HoldCycles + 10;

  initial foreach (mem[i]) mem[i] = 8'(i) ^ 8'hA5;

  function automatic void log_item(bus_kind_e kind, logic [7:0] data, logic nack);
    bus_item_t item;
    item.kind = kind;
    item.data = data;
    item.nack = nack;
    observed.push_back(item);
  endfunction

  // Is this first byte after a START the first part of the 10-bit address? For a read, only the
  // first part is sent again, after a write that sent both.
  function automatic logic matches_10();
    return shift[7:1] == {5'b11110, TargetAddr10[9:8]} && (!shift[0] || selected_10);
  endfunction

  // Release the bus and forget any transfer, for a fresh start after a failure.
  function automatic void restart();
    tgt_scl_low = 1'b0;
    tgt_sda_low = 1'b0;
    ctl_scl_low = 1'b0;
    ctl_sda_low = 1'b0;
    hold_cnt    = 0;
    stretch_cnt = 0;
    bus_busy    = 1'b0;
    selected    = 1'b0;
    selected_10 = 1'b0;
    is_addr_low = 1'b0;
    is_read     = 1'b0;
    bit_cnt     = 0;
  endfunction

  // Should the target acknowledge the byte just received?
  function automatic logic will_ack();
    if (is_addr) return shift[7:1] == TargetAddr || matches_10();
    if (is_addr_low) return selected && shift == TargetAddr10[7:0];
    return selected;
  endfunction

  function automatic void end_of_byte(logic nack);
    if (is_read) begin
      // Log the intended value, so that corruption on the bus shows up as a mismatch in L2.
      log_item(BusRead, selected ? mem[ptr] : 8'hFF, nack);
      ptr = ptr + 8'd1;
      if (nack) selected = 1'b0;  // last byte: release SDA
    end else begin
      log_item(BusWrite, shift, nack);
      if (is_addr) begin
        selected    = ~nack;
        next_read   = shift[0];
        ptr_pending = ~shift[0];
        is_addr_low = selected && !shift[0] && matches_10();
        if (!matches_10()) selected_10 = 1'b0;
      end else if (is_addr_low) begin
        selected    = ~nack;
        selected_10 = ~nack;
        is_addr_low = 1'b0;
      end else if (selected) begin
        if (ptr_pending) begin
          ptr = shift;
          ptr_pending = 1'b0;
        end else begin
          mem[ptr] = shift;
          ptr = ptr + 8'd1;
        end
      end
    end
    is_addr = 1'b0;
    is_read = next_read;
    bit_cnt = 0;
  endfunction

  // Level to drive during the bit that starts at this SCL falling edge (1 means pull low).
  function automatic logic next_drive();
    logic [7:0] value;
    if (bit_cnt == 8) return !is_read && will_ack();
    if (!is_read || !selected) return 1'b0;
    value = mem[ptr] ^ ((fault_read && bit_cnt == 7) ? 8'h01 : 8'h00);
    return ~value[3'(7 - bit_cnt)];
  endfunction

  always @(posedge clk) if (rst_n) begin : bus_fsm
    if (hold_cnt != 0) begin
      hold_cnt = hold_cnt - 1;
      if (hold_cnt == 0) tgt_sda_low = sda_next;
    end
    if (stretch_cnt != 0) begin
      stretch_cnt = stretch_cnt - 1;
      if (stretch_cnt == 0) tgt_scl_low = 1'b0;
    end

    if (sda != sda_q) sda_changed = $realtime;
    if (bus_busy && !dut_in_reset && !scl_q && scl && $realtime - sda_changed < MinSetup) begin
      setup_errors++;
      $display("[%0t] ERROR I2C: SDA changed only %0t before SCL rose", $realtime,
               $realtime - sda_changed);
    end
    if (!scl_q && scl) scl_rose = $realtime;
    if (bus_busy && scl_q && !scl && $realtime - scl_rose < min_scl_high) begin
      scl_high_errors++;
      $display("[%0t] ERROR I2C: SCL was high for only %0t", $realtime, $realtime - scl_rose);
    end

    if (scl_q && scl && sda_q && !sda) begin  // START
      log_item(BusStart, 8'h00, 1'b0);
      if (!bus_busy) gap_time = $realtime - stop_time;
      is_addr_low = 1'b0;
      bus_busy  = 1'b1;
      is_addr   = 1'b1;
      is_read   = 1'b0;
      next_read = 1'b0;
      selected  = 1'b0;
      bit_cnt   = 0;
    end else if (scl_q && scl && !sda_q && sda) begin  // STOP
      log_item(BusStop, 8'h00, 1'b0);
      stop_time = $realtime;
      selected_10 = 1'b0;
      bus_busy = 1'b0;
      selected = 1'b0;
      is_read  = 1'b0;
    end else if (bus_busy && !scl_q && scl) begin  // SCL rises: sample
      if (bit_cnt < 8) begin
        shift   = {shift[6:0], sda};
        bit_cnt = bit_cnt + 1;
      end else begin
        end_of_byte(sda);
        bit_cnt = 9;  // wait for the falling edge that ends the acknowledge bit
      end
    end else if (bus_busy && scl_q && !scl) begin  // SCL falls: drive the next bit
      if (bit_cnt == 9) bit_cnt = 0;
      sda_next = next_drive();
      hold_cnt = HoldCycles;
      if ($urandom_range(99, 0) < stretch_percent) begin
        stretch_cnt = $urandom_range(stretch_max, StretchMin);
        tgt_scl_low = 1'b1;
        stretch_bit = bit_cnt;
        stretches++;
      end
    end
    scl_q = scl;
    sda_q = sda;
  end

  // ------------------------------------------------------------------------------------------
  // Competing controller
  // ------------------------------------------------------------------------------------------
  // It keeps to the I2C rules for arbitration: SCL is low for as long as any controller holds it
  // low, and high until the first one pulls it low. A controller that sends a 1 but sees a 0 has
  // lost, and releases the bus.
  realtime ctl_quarter = 2.5us;  // a quarter of its SCL period

  // No wait below lasts longer than this, so that a test ends even if the DUT hangs the bus.
  localparam realtime CtlTimeout = 5ms;

  // Send a START together with the DUT's. ok is 0 if the DUT sends none.
  task automatic ctl_start(output logic ok);
    realtime began;
    began = $realtime;
    while (!(scl && !sda) && $realtime - began < CtlTimeout) @(posedge clk);
    ok = scl && !sda;
    if (!ok) return;
    ctl_sda_low = 1'b1;
    #(2 * ctl_quarter);
    ctl_scl_low = 1'b1;
  endtask

  task automatic ctl_release_scl();
    realtime began;
    began = $realtime;
    ctl_scl_low = 1'b0;
    #1ps;
    while (!scl && $realtime - began < CtlTimeout) @(posedge clk);
  endtask

  // SCL is low at the start, and low again at the end unless arbitration was lost.
  task automatic ctl_bit(input logic value, input logic arbitrate, output logic seen);
    realtime rose;
    #(ctl_quarter);
    ctl_sda_low = ~value;
    #(ctl_quarter);
    ctl_release_scl();
    rose = $realtime;
    #(ctl_quarter);
    seen = sda;
    if (arbitrate && value && !seen) return;
    while (scl && $realtime - rose < 2 * ctl_quarter) @(posedge clk);
    ctl_scl_low = 1'b1;
  endtask

  task automatic ctl_write(input logic [7:0] data, output logic lost);
    logic seen;
    lost = 1'b0;
    for (int b = 7; b >= 0; b--) begin
      ctl_bit(data[b], 1'b1, seen);
      if (seen != data[b]) begin
        lost = 1'b1;
        return;
      end
    end
    ctl_bit(1'b1, 1'b0, seen);  // acknowledge
  endtask

  task automatic ctl_stop();
    #(ctl_quarter);
    ctl_sda_low = 1'b1;
    #(ctl_quarter);
    ctl_release_scl();
    #(2 * ctl_quarter);
    ctl_sda_low = 1'b0;
    #(2 * ctl_quarter);
  endtask

endinterface
