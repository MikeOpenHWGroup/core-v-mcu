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
// Assisted-by: Anthropic Claude Opus 5.6
//
// I2C at 100 kHz and 400 kHz, with the clocks that software uses: 10-bit addresses, split command
// lists, repeat count 0, waits for a time or an event, clock stretching, arbitration and soft
// reset, on both instances.
// Included by udma_tests_pkg.

class i2c_bus_test extends udma_test_base;
  localparam logic [9:0] Target = 10'h050;
  localparam logic [9:0] Target10 = 10'h2A5;

  // Standard mode and Fast mode
  localparam real Rates [2] = '{100.0e3, 400.0e3};
  localparam realtime MinSclHigh [2] = '{4us, 0.6us};

  task run();
    env.enable_clocks();
    fork
      run_port(0);
      run_port(1);
    join
    for (int unsigned line = 0; line < 4; line++) wait_for_event(line);
    repeat (3) shared_event();
    reset_during_wait();
    env.wait_idle(20000);
  endtask

  task run_port(int i);
    foreach (Rates[r]) begin
      int unsigned div;
      div = env.i2c_divider(Rates[r]);
      tb_info($sformatf("I2C%0d: %0d kHz is divider %0d", i, int'(Rates[r] / 1000.0), div));
      env.i2c_vif[i].min_scl_high = MinSclHigh[r];
      write_read(i, div, Target, 1'b0, 12);
      write_read(i, div, Target10, 1'b1, 5);
      split_lists(i, div);
      repeat_zero(i, div);
      waits(i, div);
      stretched(i, div);
    end
    // Arbitration losses and resets come last, with a read at the very end.
    foreach (Rates[r]) begin
      int unsigned div;
      div = env.i2c_divider(Rates[r]);
      env.i2c_vif[i].min_scl_high = MinSclHigh[r];
      arbitration(i, Rates[r]);
      repeat (3) reset_during_write(i, div);
    end
    write_read(i, env.i2c_divider(Rates[1]), Target, 1'b0, 8);
  endtask

  task write_read(int i, int unsigned div, logic [9:0] dev, bit ten_bit, int unsigned n);
    logic [7:0] ptr;
    ptr = 8'($urandom);
    env.i2c_run(i, udma_env::i2c_write_cmds(div, dev, ptr, udma_env::random_bytes(n), ten_bit), 0,
                0);
    env.i2c_run(i, udma_env::i2c_read_cmds(div, dev, ptr, n, ten_bit), n, 0);
  endtask

  // The next command, or its data, comes in a later TX transfer. Some drivers work this way.
  task split_lists(int i, int unsigned div);
    logic [31:0] rate;
    logic [7:0]  addr_w, addr_r;
    rate   = div;
    addr_w = {Target[6:0], 1'b0};
    addr_r = {Target[6:0], 1'b1};
    env.i2c_run(i, '{8'hE0, rate[15:8], rate[7:0], 8'h00, 8'h80, addr_w, 8'h80}, 0, 0);
    env.i2c_run(i, '{8'($urandom)}, 0, 0);  // the pointer
    env.i2c_run(i, '{8'hE0, rate[15:8], rate[7:0], 8'h00, 8'h80, addr_r, 8'hC0, 8'd3, 8'h40,
                     8'h60}, 4, 0);
    env.i2c_run(i, '{8'h20, 8'hA0, 8'd0}, 0, 0);  // STOP, and wait
  endtask

  // A read command after a repeat count of 0 is skipped, whether it is already there or comes later.
  task repeat_zero(int i, int unsigned div);
    logic [31:0] rate;
    logic [7:0]  addr_r;
    rate   = div;
    addr_r = {Target[6:0], 1'b1};
    env.i2c_run(i, '{8'hE0, rate[15:8], rate[7:0], 8'h00, 8'h80, addr_r, 8'hC0, 8'd0, 8'h40, 8'h60,
                     8'h20}, 1, 0);
    env.i2c_run(i, '{8'h00, 8'h80, addr_r, 8'hC0, 8'd0}, 0, 0);
    #($urandom_range(100, 20) * env.sb.periph_period);
    env.i2c_run(i, '{8'h40, 8'h60, 8'h20}, 1, 0);
  endtask

  // From a STOP to the next START, with a wait between them. The time without a wait is measured
  // first. I2C_CMD_WAIT waits for one cycle more than its count.
  task waits(int i, int unsigned div);
    int unsigned counts [4] = '{0, 1, 16, 255};
    realtime     bus_cycle, base;
    real         cycles;
    bit          ok, base_ok;
    bus_cycle = (4 * (div + 1) + 2) * env.sb.periph_period;
    stop_to_start(i, div, '{8'h20, 8'h00}, base, base_ok);
    foreach (counts[k]) begin
      realtime gap;
      stop_to_start(i, div, '{8'h20, 8'hA0, 8'(counts[k]), 8'h00}, gap, ok);
      if (!ok || !base_ok) continue;
      cycles = (gap - base) / bus_cycle;
      check_count++;
      if (cycles < counts[k] + 0.9 || cycles > counts[k] + 1.5) begin
        tb_error($sformatf("I2C%0d: a wait with count %0d took %0.2f cycles", i, counts[k], cycles));
      end
    end
  endtask

  // cmds holds a STOP and a START, and what comes between them.
  task stop_to_start(int i, int unsigned div, byte_q_t cmds, output realtime gap,
                     output bit ok);
    byte_q_t list;
    list = udma_env::i2c_config(div);
    list.push_back(8'h00);
    list.push_back(8'h80);
    list.push_back({Target[6:0], 1'b0});
    foreach (cmds[k]) list.push_back(cmds[k]);
    list.push_back(8'h80);
    list.push_back({Target[6:0], 1'b0});
    list.push_back(8'h20);
    env.i2c_try(i, list, 0, 0, ok);
    gap = env.i2c_vif[i].gap_time;
  endtask

  // Some stretches end before the DUT releases SCL, and some last for up to three bits.
  task stretched(int i, int unsigned div);
    realtime bit_time;
    bit_time = 4 * (div + 1) * env.sb.periph_period;
    env.i2c_stretch(i, 30, 3 * bit_time);
    repeat (4) write_read(i, div, Target, 1'b0, 3);
    env.i2c_stretch(i, 0, 0);
  endtask

  // ------------------------------------------------------------------------------------------
  // I2C_WAIT_EV
  // ------------------------------------------------------------------------------------------
  // REG_CFG_EVT gives each of the four event lines an event ID, and both controllers share it. So
  // the two controllers run these tests together. The scoreboard checks that no START comes before
  // its event.
  //
  // One transfer, a wait for an event on this line, and another transfer
  task start_with_wait(int i, int unsigned line);
    byte_q_t cmds, second;
    cmds = udma_env::i2c_write_cmds(env.i2c_divider(Rates[1]), Target, 8'($urandom),
                                    udma_env::random_bytes(1));
    cmds.push_back(8'h10 + 8'(line));
    second = udma_env::i2c_write_cmds(env.i2c_divider(Rates[1]), Target, 8'($urandom),
                                      udma_env::random_bytes(1));
    foreach (second[k]) cmds.push_back(second[k]);
    env.i2c_start(i, cmds, 0, 0);
  endtask

  // Each of the two transfers is five items on the bus: START, address, pointer, data and STOP.
  // Wait until both controllers have at most this many left.
  task wait_items_left(int unsigned items);
    realtime began;
    began = $realtime;
    while ((env.sb.i2c_expected[0].size() > items || env.sb.i2c_expected[1].size() > items) &&
           $realtime - began < 1ms) begin
      env.wait_cycles(1);
    end
  endtask

  // Long enough for a controller that is not waiting to send a START
  task pause();
    #(5 * 1s / Rates[1]);
  endtask

  // Four different event IDs
  function void pick_ids(output logic [7:0] ids [4]);
    ids[0] = 8'($urandom);
    for (int unsigned k = 1; k < 4; k++) ids[k] = ids[k-1] + 8'($urandom_range(60, 1));
  endfunction

  task finish_both();
    bit unused_ok [2];
    fork
      env.i2c_finish(0, unused_ok[0]);
      env.i2c_finish(1, unused_ok[1]);
    join
  endtask

  // Only an event on the right line ends the wait, and only if it comes after the wait has begun.
  task wait_for_event(int unsigned line);
    logic [7:0] ids [4];
    pick_ids(ids);
    env.write_reg(0, CtrlCfgEvt, {ids[3], ids[2], ids[1], ids[0]});
    for (int i = 0; i < 2; i++) start_with_wait(i, line);
    wait_items_left(8);
    env.event_vif.send_id(ids[line]);  // too early: in the first transfer
    wait_items_left(5);
    pause();
    env.event_vif.send_id(ids[0] - 8'd1);  // matches none of them
    for (int unsigned k = 0; k < 4; k++) if (k != line) env.event_vif.send_id(ids[k]);
    pause();
    env.event_vif.send_id(ids[line]);
    finish_both();
  endtask

  // Two lines have the same ID, so one event ends the waits for both.
  task shared_event();
    logic [7:0]  ids [4];
    int unsigned lines [2];
    pick_ids(ids);
    lines[0] = $urandom_range(3, 0);
    lines[1] = (lines[0] + $urandom_range(3, 1)) % 4;
    ids[lines[1]] = ids[lines[0]];
    env.write_reg(0, CtrlCfgEvt, {ids[3], ids[2], ids[1], ids[0]});
    for (int i = 0; i < 2; i++) start_with_wait(i, lines[i]);
    wait_items_left(5);
    pause();
    env.event_vif.send_id(ids[lines[0]]);
    finish_both();
  endtask

  // A soft reset ends the wait, and the second transfer does not happen. Neither does it when the
  // event comes later.
  task reset_during_wait();
    logic [7:0] ids [4];
    pick_ids(ids);
    env.write_reg(0, CtrlCfgEvt, {ids[3], ids[2], ids[1], ids[0]});
    for (int i = 0; i < 2; i++) start_with_wait(i, 0);
    wait_items_left(5);
    pause();
    for (int i = 0; i < 2; i++) env.i2c_soft_reset(i);
    env.event_vif.send_id(ids[0]);
    pause();
    for (int i = 0; i < 2; i++) write_read(i, env.i2c_divider(Rates[1]), Target, 1'b0, 3);
  endtask

  // ------------------------------------------------------------------------------------------
  // Arbitration
  // ------------------------------------------------------------------------------------------
  // Another controller starts a write at the same time. The first bit that differs decides, and
  // the controller that sends a 0 there wins. The DUT is set to the bus rate, and to 10% less: the
  // other controller then holds SCL low, and can still change SDA, after the DUT has released SCL.
  task arbitration(int i, real rate);
    real         dut_rates [3] = '{rate, 0.9 * rate, 0.9 * rate};
    logic [31:0] got;
    env.read_reg(IdI2c + i + 1, I2cStatus, got);  // clears it
    foreach (dut_rates[k]) begin
      int unsigned div;
      div = env.i2c_divider(dut_rates[k]);
      compete(i, div, rate, ArbWon);
      compete(i, div, rate, ArbLostInAddress);
      compete(i, div, rate, ArbLostInData);
    end
  endtask

  task compete(int i, int unsigned div, real rate, i2c_arbitration_e result);
    byte_q_t     dut, other;  // the bytes that each sends: address, pointer and data
    byte_q_t     cmds;
    logic [31:0] got;
    int unsigned bit_no;
    bit          other_lost;
    dut   = udma_env::random_bytes(8);
    other = dut;
    dut[0]   = {Target[6:0], 1'b0};
    other[0] = dut[0];
    bit_no   = $urandom_range(7, 0);
    case (result)
      ArbWon: begin
        dut[4][bit_no]   = 1'b0;
        other[4][bit_no] = 1'b1;
      end
      // The other controller addresses the target, and the DUT a device with a higher address.
      ArbLostInAddress: dut[0] = {Target[6:0] | 7'h08, 1'b0};
      default: begin
        dut[4][bit_no]   = 1'b1;
        other[4][bit_no] = 1'b0;
      end
    endcase

    // The other controller runs at up to the bus rate, and at least 1 / 1.25 of it.
    env.i2c_vif[i].ctl_quarter = (1s / rate) / 4.0 * (1.0 + $urandom_range(25, 0) / 100.0);
    fork
      if (result == ArbWon) begin
        env.i2c_run(i, udma_env::i2c_write_cmds(div, Target, dut[1], dut[2:$]), 0, 0);
      end else begin
        cmds = udma_env::i2c_write_cmds(div, 10'(dut[0][7:1]), dut[1], dut[2:$]);
        env.start_channel(IdI2c + i + 1, TxSaddr, env.store(cmds, 0), cmds.size(), 0);
        env.sb.expect_i2c_arbitration_loss(i, other);
      end
      other_controller(i, other, other_lost);
    join
    check_eq($sformatf("I2C%0d: the other controller lost", i), 32'(other_lost),
             32'(result == ArbWon));
    env.sb.cov.cg_i2c_arbitration.sample(other_lost ? ArbWon : result);
    #(4 * env.i2c_vif[i].ctl_quarter);
    env.read_reg(IdI2c + i + 1, I2cStatus, got);
    check_eq($sformatf("I2C%0d STATUS after %s", i, result.name()), got,
             (result == ArbWon) ? 32'h1 : 32'h3);
    if (result != ArbWon) begin
      env.i2c_soft_reset(i);
      env.i2c_run(i, udma_env::i2c_write_cmds(div, Target, 8'($urandom),
                                              udma_env::random_bytes(2)), 0, 0);
      env.read_reg(IdI2c + i + 1, I2cStatus, got);
      check_eq($sformatf("I2C%0d STATUS after the next transfer", i), got, 32'h1);
    end
  endtask

  task other_controller(int i, byte_q_t data, output bit lost);
    logic byte_lost, started;
    env.i2c_vif[i].ctl_start(started);
    lost = 1'b0;
    if (!started) begin
      tb_error($sformatf("I2C%0d: no START to compete with", i));
      return;
    end
    foreach (data[k]) begin
      if (!lost) begin
        env.i2c_vif[i].ctl_write(data[k], byte_lost);
        lost = byte_lost;
      end
    end
    if (!lost) env.i2c_vif[i].ctl_stop();
  endtask

  // ------------------------------------------------------------------------------------------
  // Soft reset
  // ------------------------------------------------------------------------------------------
  // The reset comes within a data byte, at a bit where the target does not hold SDA low, so the bus
  // is free afterwards and the next START works.
  task reset_during_write(int i, int unsigned div);
    byte_q_t     cmds;
    int unsigned bytes_before;
    realtime     began;
    cmds         = udma_env::i2c_write_cmds(div, Target, 8'($urandom), udma_env::random_bytes(16));
    bytes_before = $urandom_range(14, 4);
    env.start_channel(IdI2c + i + 1, TxSaddr, env.store(cmds, 0), cmds.size(), 0);
    env.wait_cycles(1);
    // START, address, pointer and 16 data bytes, then STOP: 20 items
    began = $realtime;
    while ((env.sb.i2c_expected[i].size() > 20 - bytes_before ||
            !(env.i2c_vif[i].bit_cnt inside {[1:6]})) && $realtime - began < 5ms) begin
      env.wait_cycles(1);
    end
    #($urandom_range(4 * (div + 1), 1) * env.sb.periph_period);
    env.i2c_soft_reset(i);
    env.i2c_run(i, udma_env::i2c_write_cmds(div, Target, 8'($urandom), udma_env::random_bytes(3)),
                0, 0);
  endtask
endclass
