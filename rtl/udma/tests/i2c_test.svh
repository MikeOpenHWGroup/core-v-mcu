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
// I2C writes, reads, a missing target and a large drop in bus speed, on both instances. Included by
// udma_tests_pkg.

class i2c_test extends udma_test_base;
  localparam logic [9:0] Target = 10'h050;
  localparam logic [9:0] Target10 = 10'h2A5;  // the same device's 10-bit address
  localparam logic [9:0] Missing = 10'h02A;

  task run();
    env.enable_clocks();
    fork
      run_port(0);
      run_port(1);
    join
    late_bytes();
    env.wait_idle(20000);
  endtask

  // L2 grants one access at a time, further apart than the bytes on the bus, which take about 630
  // peripheral clock cycles. The controller must then wait between bytes, and continue at any
  // point of its clock divider's period.
  task late_bytes();
    bit done = 1'b0;
    env.l2_vif.grant_percent = 100;
    fork
      begin
        fork
          write_read(0, 16, 8'($urandom), 128, 0);
          write_read(1, 16, 8'($urandom), 128, 0);
        join
        done = 1'b1;
      end
      while (!done) begin
        env.l2_vif.hold_ro = 1'b1;
        env.l2_vif.hold_wo = 1'b1;
        #($urandom_range(760, 700) * env.sb.periph_period);
        env.wait_cycles(1);
        env.l2_vif.hold_ro = 1'b0;
        env.l2_vif.hold_wo = 1'b0;
        env.wait_cycles(1);
      end
    join
    env.l2_vif.grant_percent = 70;
  endtask

  task run_port(int i);
    int unsigned lengths [5] = '{127, 128, 129, 130, 254};
    write_read(i, 20, 8'h00, 1, 0);
    write_read(i, 16, 8'h37, 16, 1);
    write_read(i, 33, 8'hF8, 12, 3);  // the target's pointer wraps
    // Repeat counts on both sides of 128, and the largest one, 255. That allows 254 bytes of write
    // data after the pointer, or 256 bytes of read data, as the last read is a separate command.
    foreach (lengths[k]) write_read(i, 16, 8'($urandom), lengths[k], k % 4);
    env.i2c_run(i, udma_env::i2c_read_cmds(16, Target, 8'h55, 256), 256, 1);
    missing_target(i);
    divider_drop(i);
    write_read(i, 300, 8'h80, 3, 2);  // divider wider than 8 bits
    status_register(i);
  endtask

  task write_read(int i, int unsigned div, logic [7:0] ptr, int unsigned n,
                  int unsigned misalign, bit ten_bit = 1'b0);
    logic [9:0] dev;
    dev = ten_bit ? Target10 : Target;
    env.i2c_run(i, udma_env::i2c_write_cmds(div, dev, ptr, udma_env::random_bytes(n), ten_bit), 0,
                misalign);
    env.i2c_run(i, udma_env::i2c_read_cmds(div, dev, ptr, n, ten_bit), n, misalign);
  endtask

  // Nobody acknowledges. The controller has no way to report this, so it runs the whole list.
  task missing_target(int i);
    env.i2c_run(i, udma_env::i2c_write_cmds(20, Missing, 8'h00, udma_env::random_bytes(2)), 0, 0);
    env.i2c_run(i, udma_env::i2c_read_cmds(20, Missing, 8'h00, 2), 2, 0);
  endtask

  // The divider for an SCL rate. Each bit has four phases of divider + 1 peripheral clock cycles.
  function int unsigned divider_for(real hz);
    return int'(1.0e9 / (4.0 * hz * (env.sb.periph_period / 1ns))) - 1;
  endfunction

  // A device at 400 kHz straight after one at 10 kHz, as on a bus shared by an SMBus device and an
  // EEPROM. The controller samples SCL and SDA every divider / 4 cycles, and its START must be seen
  // even if the I2C_CMD_CFG for the fast device comes partway through a slow sampling interval. The
  // controller takes I2C_CMD_CFG only after the last phase of the slow STOP, which can end after
  // i2c_run does. Waiting for that phase, and then a random time of up to four sampling intervals,
  // moves the I2C_CMD_CFG within the interval.
  task divider_drop(int i);
    int unsigned slow, fast;
    logic [31:0] got;
    slow = divider_for(10.0e3);
    fast = divider_for(400.0e3);
    tb_info($sformatf("I2C%0d: 10 kHz is divider %0d, 400 kHz is divider %0d", i, slow, fast));
    repeat (4) begin
      env.i2c_run(i, udma_env::i2c_write_cmds(slow, Target, 8'($urandom),
                                              udma_env::random_bytes(0)), 0, 0);
      #((slow + 1 + $urandom_range(slow, 0)) * env.sb.periph_period);
      env.read_reg(IdI2c + i + 1, I2cStatus, got);
      env.i2c_run(i, udma_env::i2c_write_cmds(fast, Target, 8'($urandom),
                                              udma_env::random_bytes(2)), 0, 0);
      env.read_reg(IdI2c + i + 1, I2cStatus, got);
      check_eq($sformatf("I2C%0d STATUS after a fast transfer that follows a slow one", i),
               got, 32'h1);
    end
  endtask

  // BUSY was set by the transfers above, and reading clears it.
  task status_register(int i);
    logic [31:0] got;
    env.read_reg(IdI2c + i + 1, I2cStatus, got);
    check_eq($sformatf("I2C%0d STATUS after transfers", i), got, 32'h1);
    env.read_reg(IdI2c + i + 1, I2cStatus, got);
    check_eq($sformatf("I2C%0d STATUS after read", i), got, 32'h0);
  endtask
endclass
