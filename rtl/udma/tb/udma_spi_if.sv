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
// Monitor for all four chip selects of a QSPI port, and SPI device on the three without a flash.
//
// The scoreboard fills "plan" with what must happen on the pins: chip selects that fall and rise,
// words, and dummy clocks. The monitor checks the pins against it, and the device sends the reply
// words that it holds. A real quad device knows from its opcodes how many lanes to use and in
// which direction; this one knows it from the plan.
//
// After something that is not in the plan, the port has failed: everything is ignored until
// restart, so that one failure gives one error.

interface udma_spi_if
  import udma_tb_pkg::*;
(
  input logic       rst_n,
  input logic       sclk,
  input logic [3:0] cs_n,
  input logic [3:0] io,
  input logic [1:0] flash_cs  // the port's number, and the chip select of its flash
);
  logic [3:0] drive = '0;  // the device's outputs
  logic [3:0] drive_en = '0;

  udma_spi_plan plan = new();
  bit           failed = 1'b0;
  int unsigned  activity = 0;  // counts what happens on the pins, so that a hang can be noticed

  // How long the last wait in the plan took, in SPI clocks. A test can check the upper limit; the
  // monitor cannot, because the next command may still be on its way from L2.
  real          last_wait = 0.0;

  bit           selected = 1'b0;
  spi_pin_t     frame;           // the PinSelect item of this frame
  int unsigned  clock_no = 0;    // clocks seen of the first item in the plan
  logic [31:0]  word = '0;       // bits received of that item
  realtime      last_time = 0;   // the last sampling edge, or the fall of chip select
  bit           clocked = 1'b0;  // there was a sampling edge in this frame
  realtime      min_period = 0;  // the shortest time between two of them, 0 for none yet

  function automatic string port_name();
    return $sformatf("QSPI%0d pins: ", flash_cs);
  endfunction

  function automatic void fail(string msg);
    tb_error({port_name(), msg});
    failed   = 1'b1;
    drive_en = '0;
  endfunction

  // Forget the plan and the current frame.
  function automatic void restart();
    plan.items.delete();
    failed   = 1'b0;
    selected = 1'b0;
    clock_no = 0;
    drive_en = '0;
  endfunction

  function automatic bit next_is(spi_pin_e kind);
    return plan.items.size() != 0 && plan.items[0].kind == kind;
  endfunction

  // The bit of a word that is on lane k in clock n. In quad mode, lane 3 has the most significant
  // of the four bits, whichever end of the word goes first.
  function automatic int unsigned bit_no(spi_pin_t item, int unsigned n, int unsigned k);
    int unsigned lanes;
    lanes = item.quad ? 4 : 1;
    return (item.lsb_first ? lanes * n : item.bits - lanes * (n + 1)) + k;
  endfunction

  // Put the device's next bits on the pins. The scoreboard calls this too, after it has added to
  // the plan of a frame that is under way.
  function automatic void drive_next();
    drive_en = '0;
    if (!selected || failed || frame.cs == flash_cs || !next_is(PinWord)) return;
    if (!plan.items[0].device_sends) return;
    if (plan.items[0].quad) begin
      drive_en = '1;
      for (int unsigned k = 0; k < 4; k++) begin
        drive[k] = plan.items[0].reply[5'(bit_no(plan.items[0], clock_no, k))];
      end
    end else begin
      drive_en[1] = 1'b1;
      drive[1]    = plan.items[0].reply[5'(bit_no(plan.items[0], clock_no, 0))];
    end
  endfunction

  function automatic void check_wait(int unsigned clocks);
    if (clocks == 0) return;
    last_wait = ($realtime - last_time) / frame.period;
    check_count++;
    if (last_wait < real'(clocks) - 0.01) begin
      tb_error({port_name(), $sformatf("a wait of %0d clocks took only %0.1f", clocks,
                                       last_wait)});
    end
  endfunction

  always @(cs_n) if (rst_n && !failed) begin : chip_select
    int unsigned low;
    activity++;
    low = $countones(~cs_n);
    if (low > 1) begin
      fail($sformatf("more than one chip select is active (%04b)", ~cs_n));
    end else if (selected && low == 0) begin
      deselect();
    end else if (selected) begin
      fail("another chip select fell in the middle of a frame");
    end else if (low == 1) begin
      select();
    end
  end

  function automatic void select();
    if (!next_is(PinSelect) || cs_n[plan.items[0].cs] || sclk != plan.items[0].cpol) begin
      fail($sformatf("unexpected fall of chip select (%04b), with the clock %0d", ~cs_n, sclk));
      return;
    end
    frame      = plan.items.pop_front();
    selected   = 1'b1;
    clock_no   = 0;
    clocked    = 1'b0;
    min_period = 0;
    last_time  = $realtime;
    if (!frame.cpha) drive_next();
  endfunction

  function automatic void deselect();
    if (!next_is(PinDeselect) || clock_no != 0) begin
      fail($sformatf("chip select rose too early, after %0d clocks of an item", clock_no));
      return;
    end
    check_wait(plan.items[0].wait_clocks);
    void'(plan.items.pop_front());
    selected = 1'b0;
    drive_en = '0;
    if (min_period != 0) begin
      check_count++;
      if (min_period < 0.99 * frame.period || min_period > 1.01 * frame.period) begin
        tb_error({port_name(), $sformatf("the clock period is %0.3f ns, expected %0.3f ns",
                                         min_period / 1ns, frame.period / 1ns)});
      end
    end
  endfunction

  // With CPHA = 0, data is sampled on the first edge of each clock and changes on the second.
  // With CPHA = 1, it changes on the first edge and is sampled on the second.
  always @(sclk) if (rst_n && selected && !failed) begin : clock
    if ((sclk != frame.cpol) != frame.cpha) sample();
    else drive_next();
  end

  function automatic void sample();
    realtime period;
    spi_pin_t item;
    activity++;
    if (!next_is(PinWord) && !next_is(PinDummy)) begin
      fail("unexpected clock");
      return;
    end
    item = plan.items[0];
    if (clock_no == 0) check_wait(item.wait_clocks);
    period = $realtime - last_time;
    if (clocked && (min_period == 0 || period < min_period)) min_period = period;
    last_time = $realtime;
    clocked   = 1'b1;

    if (item.kind == PinWord && item.dut_sends) begin
      if (clock_no == 0) word = '0;
      for (int unsigned k = 0; k < (item.quad ? 4 : 1); k++) begin
        word[5'(bit_no(item, clock_no, k))] = io[k];
      end
    end
    clock_no++;
    if (clock_no == item.clocks) begin
      if (item.kind == PinWord && item.dut_sends) begin
        check_eq({port_name(), $sformatf("%0d-bit word on chip select %0d", item.bits, frame.cs)},
                 word, item.sent);
      end
      void'(plan.items.pop_front());
      clock_no = 0;
    end
  endfunction

endinterface
