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
// UART TX and RX through L2 and through the DATA register, receive overflow, RX_CLEAN_FIFO, one
// direction at a time, parity errors and the largest divider, on both instances. Everything else
// runs at the highest baud rate that the User Manual supports; uart_baud_test covers the others.
// Included by udma_tests_pkg.

class uart_test extends udma_test_base;
  localparam logic [31:0] RxIrqEn     = 32'h1;   // IRQ_EN.RX_IRQ_EN
  localparam logic [31:0] ErrIrqEn    = 32'h2;   // IRQ_EN.ERR_IRQ_EN
  localparam logic [31:0] RxPollingEn = 32'h10;  // UART_SETUP.RX_POLLING_EN
  localparam logic [31:0] RxCleanFifo = 32'h20;  // UART_SETUP.RX_CLEAN_FIFO

  task run();
    env.enable_clocks();
    fork
      run_port(0);
      run_port(1);
    join
    overflow_to_l2();
    top_of_l2($urandom_range(1));
    env.wait_idle(20000);
  endtask

  // A TX buffer and then an RX buffer whose last byte is the last byte of L2. The lengths give
  // every start alignment.
  task top_of_l2(int i);
    env.uart_setup(i, UartMaxBaud, 8, 1'b0, 1'b0, 0);
    env.uart_tx(i, udma_env::random_bytes($urandom_range(40, 1)), 0, 1'b1);
    drain(i);
    env.uart_rx(i, udma_env::random_bytes($urandom_range(40, 1)), 0, 1'b1);
    drain(i);
  endtask

  // While L2 grants no writes, both UARTs fill up and lose characters in the middle of a transfer.
  // The rest must reach L2 in order, once L2 grants writes again. Holding L2 stops both UARTs, so
  // this runs when neither port has another test in progress.
  task overflow_to_l2();
    logic [31:0] got;
    int unsigned lost_before [2];
    int unsigned to_lose;
    bit          sent;
    for (int i = 0; i < 2; i++) begin
      env.write_reg(IdUart + i + 1, UartIrqEn, ErrIrqEn);
      env.uart_setup(i, UartMaxBaud, 8, 1'b0, 1'b0, 0);
      lost_before[i] = env.uart_vif[i].overflows;
    end
    to_lose = $urandom_range(6, 2);
    sent    = 1'b0;
    fork
      begin
        fork
          env.uart_rx(0, udma_env::random_bytes(30), $urandom_range(3));
          env.uart_rx(1, udma_env::random_bytes(30), $urandom_range(3));
        join
        sent = 1'b1;
      end
      begin
        // A few characters reach L2 first.
        #($urandom_range(80, 20) * env.uart_vif[0].bit_time);
        env.l2_vif.hold_wo = 1'b1;
        while (!sent && (env.uart_vif[0].overflows < lost_before[0] + to_lose ||
                         env.uart_vif[1].overflows < lost_before[1] + to_lose)) begin
          env.wait_cycles(1);
        end
        env.l2_vif.hold_wo = 1'b0;
      end
    join
    for (int i = 0; i < 2; i++) begin
      drain(i);
      check_eq($sformatf("UART%0d lost characters while L2 was held", i),
               32'(env.uart_vif[i].overflows >= lost_before[i] + to_lose), 32'h1);
      env.read_reg(IdUart + i + 1, UartError, got);
      check_eq($sformatf("UART%0d ERROR after an overflow in a transfer", i), got, 32'h1);
      env.read_reg(IdUart + i + 1, UartError, got);
      check_eq($sformatf("UART%0d ERROR after read", i), got, 32'h0);
      env.write_reg(IdUart + i + 1, UartIrqEn, 32'h0);
    end
  endtask

  task run_port(int i);
    // Every combination of data width, parity and stop bits
    for (int unsigned format = 0; format < 16; format++) begin
      full_duplex(i, UartMaxBaud, 5 + format / 4, format[0], format[1], $urandom_range(12, 2),
                  $urandom_range(3));
    end
    full_duplex(i, UartMaxBaud, 8, 1'b1, 1'b1, 1, 3);    // shortest transfer
    full_duplex(i, UartMaxBaud, 8, 1'b1, 1'b0, 200, 1);  // longer than any internal buffer
    back_to_back(i);
    polled_receive(i);
    polling_mode(i);
    overflow(i);
    clean_fifo(i);
    one_direction(i);
    parity_errors(i);
    largest_divider(i);
  endtask

  task full_duplex(int i, real baud, int unsigned bits, bit parity, bit two_stop,
                   int unsigned n, int unsigned misalign, bit random_gaps = 1'b0);
    env.uart_setup(i, baud, bits, parity, two_stop, 0);
    fork
      env.uart_tx(i, udma_env::random_bytes(n), misalign);
      env.uart_rx(i, udma_env::random_bytes(n), misalign, 1'b0, random_gaps);
    join
    drain(i);
  endtask

  // Queue a second TX buffer while the first is still running.
  task back_to_back(int i);
    env.uart_setup(i, UartMaxBaud, 8, 1'b0, 1'b0, 0);
    env.uart_tx(i, udma_env::random_bytes(20), 0);
    env.uart_tx(i, udma_env::random_bytes(13), 2);
    drain(i);
  endtask

  // The next character in DATA, and VALID before and after reading it.
  task read_char(int i, logic [7:0] data, string what);
    logic [31:0] got;
    env.read_reg(IdUart + i + 1, UartValid, got);
    check_eq($sformatf("UART%0d VALID %s", i, what), got, 32'h1);
    env.read_reg(IdUart + i + 1, UartData, got);
    check_eq($sformatf("UART%0d DATA %s", i, what), got, {24'h0, data});
    env.wait_cycles(20);
    env.read_reg(IdUart + i + 1, UartValid, got);
    check_eq($sformatf("UART%0d VALID after reading DATA %s", i, what), got, 32'h0);
  endtask

  // With the RX interrupt enabled, characters go to the DATA register instead of L2.
  task polled_receive(int i);
    logic [7:0] data;
    env.write_reg(IdUart + i + 1, UartIrqEn, RxIrqEn);
    env.uart_setup(i, UartMaxBaud, 8, 1'b0, 1'b0, 0);
    repeat (4) begin
      data = 8'($urandom);
      env.uart_send(i, data, 1'b0, 1'b0);
      env.wait_cycles(100);
      read_char(i, data, "with RX_IRQ_EN");
    end
    env.write_reg(IdUart + i + 1, UartIrqEn, 32'h0);
  endtask

  // RX_POLLING_EN also sends characters to DATA, and there is no character event, even with
  // RX_IRQ_EN set.
  task polling_mode(int i);
    logic [7:0] data;
    for (int irq = 0; irq < 2; irq++) begin
      env.write_reg(IdUart + i + 1, UartIrqEn, irq != 0 ? RxIrqEn : 32'h0);
      env.uart_setup(i, UartMaxBaud, 8, 1'b0, 1'b0, RxPollingEn);
      repeat (2) begin
        data = 8'($urandom);
        env.uart_send(i, data, 1'b0, 1'b0);
        env.wait_cycles(100);
        read_char(i, data, "in polling mode");
      end
    end
    env.write_reg(IdUart + i + 1, UartIrqEn, 32'h0);
  endtask

  // When only DATA reads empty the RX FIFO, it holds one character: its full detector counts it as
  // full while two or fewer of its four places are free. Each further character is lost, sets
  // OVERFLOW_ERR and, with ERR_IRQ_EN, raises the error event.
  task overflow(int i);
    logic [31:0] got;
    byte_q_t     sent;
    int unsigned lost_before;
    for (int err_irq = 0; err_irq < 2; err_irq++) begin
      env.write_reg(IdUart + i + 1, UartIrqEn, err_irq != 0 ? ErrIrqEn : 32'h0);
      env.uart_setup(i, UartMaxBaud, 8, 1'b0, 1'b0, RxPollingEn);
      sent        = udma_env::random_bytes($urandom_range(4, 2));
      lost_before = env.uart_vif[i].overflows;
      foreach (sent[k]) env.uart_send(i, sent[k], 1'b0, 1'b0);
      env.wait_cycles(100);
      check_eq($sformatf("UART%0d characters lost", i), env.uart_vif[i].overflows - lost_before,
               sent.size() - 1);
      env.read_reg(IdUart + i + 1, UartError, got);
      check_eq($sformatf("UART%0d ERROR after an overflow", i), got, 32'h1);
      env.read_reg(IdUart + i + 1, UartError, got);
      check_eq($sformatf("UART%0d ERROR after read", i), got, 32'h0);
      read_char(i, sent[0], "after an overflow");
    end
    env.write_reg(IdUart + i + 1, UartIrqEn, 32'h0);
  endtask

  // RX_CLEAN_FIFO empties the RX FIFO, including the character waiting in DATA, and leaves the
  // other UART_SETUP fields as they were, whatever the other bits of the write.
  task clean_fifo(int i);
    logic [31:0] setup, got;
    logic [7:0]  data;
    env.uart_setup(i, UartMaxBaud, 8, 1'b0, 1'b0, RxPollingEn);
    env.read_reg(IdUart + i + 1, UartSetup, setup);
    env.uart_send(i, 8'($urandom), 1'b0, 1'b0);  // left in the FIFO
    env.wait_cycles(100);
    env.write_reg(IdUart + i + 1, UartSetup, $urandom | RxCleanFifo);
    env.wait_cycles(20);
    env.read_reg(IdUart + i + 1, UartSetup, got);
    check_eq($sformatf("UART%0d SETUP after RX_CLEAN_FIFO", i), got, setup);
    env.read_reg(IdUart + i + 1, UartValid, got);
    check_eq($sformatf("UART%0d VALID after RX_CLEAN_FIFO", i), got, 32'h0);
    data = 8'($urandom);
    env.uart_send(i, data, 1'b0, 1'b0);
    env.wait_cycles(100);
    read_char(i, data, "after RX_CLEAN_FIFO");
  endtask

  // With only EN_TX set, the DUT ignores characters sent to it. With only EN_RX set, its TX line
  // stays high.
  task one_direction(int i);
    logic [31:0] got;
    int unsigned low;
    bit          done;
    env.uart_setup(i, UartMaxBaud, 8, 1'b0, 1'b0, RxPollingEn, 1'b1, 1'b0);
    fork
      env.uart_tx(i, udma_env::random_bytes(6), 0);
      repeat (3) env.uart_vif[i].send(8'($urandom), 1'b0);  // RX is off, so nothing expects it
    join
    drain(i);
    env.read_reg(IdUart + i + 1, UartValid, got);
    check_eq($sformatf("UART%0d VALID with only EN_TX", i), got, 32'h0);

    env.uart_setup(i, UartMaxBaud, 8, 1'b0, 1'b0, 0, 1'b0, 1'b1);
    low  = 0;
    done = 1'b0;
    fork
      begin
        env.uart_rx(i, udma_env::random_bytes(6), 0);
        done = 1'b1;
      end
      while (!done) begin
        env.wait_cycles(1);
        if (env.uart_vif[i].dut_tx !== 1'b1) low++;
      end
    join
    drain(i);
    check_eq($sformatf("UART%0d cycles with TX low with only EN_RX", i), low, 0);
  endtask

  // A character with bad parity is dropped and sets PARITY_ERR, with and without ERR_IRQ_EN.
  task parity_errors(int i);
    logic [31:0] got;
    for (int err_irq = 0; err_irq < 2; err_irq++) begin
      env.write_reg(IdUart + i + 1, UartIrqEn, err_irq != 0 ? ErrIrqEn : 32'h0);
      env.uart_setup(i, UartMaxBaud, 8, 1'b1, 1'b0, 0);
      repeat (2) begin
        env.uart_send(i, 8'($urandom), 1'b1, 1'b0);
        env.wait_cycles(100);
        env.read_reg(IdUart + i + 1, UartError, got);
        check_eq($sformatf("UART%0d parity error flag", i), got, 32'h2);
        env.read_reg(IdUart + i + 1, UartError, got);
        check_eq($sformatf("UART%0d ERROR after read", i), got, 32'h0);
      end
    end
    env.write_reg(IdUart + i + 1, UartIrqEn, 32'h0);
    full_duplex(i, UartMaxBaud, 8, 1'b1, 1'b0, 4, 0);  // still working afterwards
  endtask

  // One character with DIV = 65535, which uses every bit of the divider.
  task largest_divider(int i);
    full_duplex(i, env.uart_min_baud(), 5, 1'b0, 1'b0, 1, 0);
  endtask

  // Changing the format needs an idle line. The limit allows 5 ms, and a frame of 12 bits for each
  // character still to be sent, plus 40 for a transfer that is queued.
  task drain(int i);
    realtime limit;
    limit = $realtime + 5ms +
            12 * (env.sb.uart_tx_expected[i].size() + 40) * env.uart_vif[i].bit_time;
    while ((env.sb.uart_tx_expected[i].size() != 0 || env.sb.uart_rx[i].busy() ||
            env.sb.uart_tx[i].busy()) && $realtime < limit) begin
      env.wait_cycles(20);
    end
    if ($realtime >= limit) tb_error($sformatf("UART%0d: transfer did not finish", i));
    #(3 * env.uart_vif[i].bit_time);  // let the last stop bits finish
  endtask
endclass
