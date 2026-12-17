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
// UART TX and RX through L2 on both instances. Included by udma_tests_pkg.

class uart_test extends udma_test_base;

  task run();
    env.enable_clocks();
    fork
      run_port(0);
      run_port(1);
    join
    env.wait_idle(20000);
  endtask

  task run_port(int i);
    // Every data width, with and without parity and the second stop bit
    for (int unsigned bits = 5; bits <= 8; bits++) begin
      full_duplex(i, $urandom_range(40, 8), bits, bits[0], bits[1], $urandom_range(24, 1),
                  $urandom_range(3));
    end
    full_duplex(i, 8, 8, 1'b1, 1'b1, 1, 3);     // shortest transfer
    full_duplex(i, 10, 8, 1'b1, 1'b0, 200, 1);  // longer than any internal buffer
    back_to_back(i);
    polled_receive(i);
    parity_errors(i);
  endtask

  task full_duplex(int i, int unsigned div, int unsigned bits, bit parity, bit two_stop,
                   int unsigned n, int unsigned misalign);
    env.uart_setup(i, div, bits, parity, two_stop, 0);
    fork
      env.uart_tx(i, udma_env::random_bytes(n), misalign);
      env.uart_rx(i, udma_env::random_bytes(n), misalign);
    join
    drain(i);
  endtask

  // Queue a second TX buffer while the first is still running.
  task back_to_back(int i);
    env.uart_setup(i, 16, 8, 1'b0, 1'b0, 0);
    env.uart_tx(i, udma_env::random_bytes(20), 0);
    env.uart_tx(i, udma_env::random_bytes(13), 2);
    drain(i);
  endtask

  // With the RX interrupt enabled, characters go to the DATA register instead of L2.
  task polled_receive(int i);
    logic [31:0] got;
    logic [7:0]  data;
    env.write_reg(IdUart + i + 1, UartIrqEn, 32'h1);
    env.uart_setup(i, 12, 8, 1'b0, 1'b0, 0);
    repeat (4) begin
      data = 8'($urandom);
      env.uart_send(i, data, 1'b0, 1'b0);
      env.wait_cycles(100);
      env.read_reg(IdUart + i + 1, UartValid, got);
      check_eq($sformatf("UART%0d VALID", i), got, 32'h1);
      env.read_reg(IdUart + i + 1, UartData, got);
      check_eq($sformatf("UART%0d DATA", i), got, {24'h0, data});
      env.wait_cycles(20);
      env.read_reg(IdUart + i + 1, UartValid, got);
      check_eq($sformatf("UART%0d VALID after read", i), got, 32'h0);
    end
    env.write_reg(IdUart + i + 1, UartIrqEn, 32'h0);
  endtask

  task parity_errors(int i);
    logic [31:0] got;
    env.write_reg(IdUart + i + 1, UartIrqEn, 32'h2);
    env.uart_setup(i, 12, 8, 1'b1, 1'b0, 0);
    repeat (2) begin
      env.uart_send(i, 8'($urandom), 1'b1, 1'b0);
      env.wait_cycles(100);
      env.read_reg(IdUart + i + 1, UartError, got);
      check_eq($sformatf("UART%0d parity error flag", i), got, 32'h2);
      env.read_reg(IdUart + i + 1, UartError, got);
      check_eq($sformatf("UART%0d ERROR after read", i), got, 32'h0);
    end
    env.write_reg(IdUart + i + 1, UartIrqEn, 32'h0);
    full_duplex(i, 12, 8, 1'b1, 1'b0, 4, 0);  // still working afterwards
  endtask

  // Changing the format needs an idle line.
  task drain(int i);
    int unsigned n;
    n = 0;
    while ((env.sb.uart_tx_expected[i].size() != 0 || env.sb.uart_rx[i].busy() ||
            env.sb.uart_tx[i].busy()) && n < 500000) begin
      env.wait_cycles(20);
      n += 20;
    end
    if (n >= 500000) tb_error($sformatf("UART%0d: transfer did not finish", i));
    env.wait_cycles(400);  // let the last stop bits finish
  endtask
endclass
