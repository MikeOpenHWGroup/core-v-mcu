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
// All six in-scope peripherals at once, with a changing L2 grant rate.
// Included by udma_tests_pkg.

class concurrent_test extends udma_test_base;

  task run();
    uart_test uart;
    qspi_test qspi;
    i2c_test  i2c;
    uart     = new();
    qspi     = new();
    i2c      = new();
    uart.env = env;
    qspi.env = env;
    i2c.env  = env;
    env.enable_clocks();
    fork
      uart.run_port(0);
      uart.run_port(1);
      qspi.run_port(0);
      qspi.run_port(1);
      i2c.run_port(0);
      i2c.run_port(1);
      vary_grants();
    join
    env.wait_idle(20000);
  endtask

  task vary_grants();
    repeat (40) begin
      env.l2_vif.grant_percent = $urandom_range(100, 30);
      env.wait_cycles(5000);
    end
  endtask
endclass
