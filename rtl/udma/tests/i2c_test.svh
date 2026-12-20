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
// I2C writes, reads and a missing target on both instances. Included by udma_tests_pkg.

class i2c_test extends udma_test_base;
  localparam logic [6:0] Target = 7'h50;
  localparam logic [6:0] Missing = 7'h2A;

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
    write_read(i, 300, 8'h80, 3, 2);  // divider wider than 8 bits
    status_register(i);
  endtask

  task write_read(int i, int unsigned div, logic [7:0] ptr, int unsigned n,
                  int unsigned misalign);
    env.i2c_run(i, udma_env::i2c_write_cmds(div, Target, ptr, udma_env::random_bytes(n)), 0,
                misalign);
    env.i2c_run(i, udma_env::i2c_read_cmds(div, Target, ptr, n), n, misalign);
  endtask

  // Nobody acknowledges. The controller has no way to report this, so it runs the whole list.
  task missing_target(int i);
    env.i2c_run(i, udma_env::i2c_write_cmds(20, Missing, 8'h00, udma_env::random_bytes(2)), 0, 0);
    env.i2c_run(i, udma_env::i2c_read_cmds(20, Missing, 8'h00, 2), 2, 0);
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
