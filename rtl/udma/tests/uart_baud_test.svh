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
// One combination of baud rate, parity and stop bits, with 8 data bits: a transfer in each
// direction at once, on both instances, with random gaps between the characters sent to the DUT.
// The combination comes from the plusargs BAUD, PARITY (0 or 1) and STOP_BITS (1 or 2).
// "make regression" runs all 28. Included by udma_tests_pkg.

class uart_baud_test extends udma_test_base;
  // Characters per transfer: fewer at the low rates, where 16 characters already take 0.6 s.
  function int unsigned length(int unsigned baud);
    if (baud < 2400) return 16;
    return (baud < 9600) ? 64 : 256;
  endfunction

  task run();
    uart_test    uart;
    int unsigned baud, parity, stop_bits;
    if (!$value$plusargs("BAUD=%d", baud)) baud = UartMaxBaud;
    if (!$value$plusargs("PARITY=%d", parity)) parity = 0;
    if (!$value$plusargs("STOP_BITS=%d", stop_bits)) stop_bits = 1;
    if (!(baud inside {UartBauds}) || parity > 1 || !(stop_bits inside {1, 2})) begin
      tb_error($sformatf("no such combination: %0d baud, parity %0d, %0d stop bits", baud, parity,
                         stop_bits));
      return;
    end
    uart     = new();
    uart.env = env;
    env.enable_clocks();
    tb_info($sformatf("%0d baud, DIV %0d, parity %0d, %0d stop bits", baud, env.sb.uart_div(baud),
                      parity, stop_bits));
    fork
      uart.full_duplex(0, baud, 8, parity[0], stop_bits == 2, length(baud), $urandom_range(3),
                       1'b1);
      uart.full_duplex(1, baud, 8, parity[0], stop_bits == 2, length(baud), $urandom_range(3),
                       1'b1);
    join
    env.wait_idle(20000);
  endtask
endclass
