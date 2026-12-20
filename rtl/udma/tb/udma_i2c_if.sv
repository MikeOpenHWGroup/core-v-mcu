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
// I2C bus monitor and target device.
//
// The target answers one 7-bit address and holds 256 bytes. The first byte written after the
// address sets the memory pointer, which then increments with every byte. Any other address is
// not acknowledged. Everything seen on the bus is logged for the scoreboard.

interface udma_i2c_if
  import udma_types_pkg::*;
(
  input logic clk,  // sampling clock, much faster than SCL
  input logic rst_n
);
  localparam logic [6:0] TargetAddr = 7'h50;
  localparam int unsigned HoldCycles = 5;  // SDA hold time after SCL falls
  // SDA must be stable this long before SCL rises: the I2C minimum for Fast-mode Plus, which is
  // the shortest of the modes.
  localparam realtime MinSetup = 50ns;

  // Open-drain bus: each side can only pull low.
  logic dut_scl_oe, dut_scl_o;
  logic dut_sda_oe, dut_sda_o;
  logic tgt_sda_low = 1'b0;
  wire  scl = ~(dut_scl_oe & ~dut_scl_o);
  wire  sda = ~(dut_sda_oe & ~dut_sda_o) & ~tgt_sda_low;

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
  logic [7:0]  ptr = '0;
  logic [7:0]  shift = '0;
  int unsigned bit_cnt = 0;
  logic        sda_next = 1'b0;
  int unsigned hold_cnt = 0;
  realtime     sda_changed = 0;
  int unsigned setup_errors = 0;

  initial foreach (mem[i]) mem[i] = 8'(i) ^ 8'hA5;

  function automatic void log_item(bus_kind_e kind, logic [7:0] data, logic nack);
    bus_item_t item;
    item.kind = kind;
    item.data = data;
    item.nack = nack;
    observed.push_back(item);
  endfunction

  // Should the target acknowledge the byte just received?
  function automatic logic will_ack();
    return is_addr ? (shift[7:1] == TargetAddr) : selected;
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

    if (sda != sda_q) sda_changed = $realtime;
    if (bus_busy && !scl_q && scl && $realtime - sda_changed < MinSetup) begin
      setup_errors++;
      $display("[%0t] ERROR I2C: SDA changed only %0t before SCL rose", $realtime,
               $realtime - sda_changed);
    end

    if (scl_q && scl && sda_q && !sda) begin  // START
      log_item(BusStart, 8'h00, 1'b0);
      bus_busy  = 1'b1;
      is_addr   = 1'b1;
      is_read   = 1'b0;
      next_read = 1'b0;
      selected  = 1'b0;
      bit_cnt   = 0;
    end else if (scl_q && scl && !sda_q && sda) begin  // STOP
      log_item(BusStop, 8'h00, 1'b0);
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
    end
    scl_q = scl;
    sda_q = sda;
  end

endinterface
