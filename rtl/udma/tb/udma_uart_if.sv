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
// UART link partner. It decodes everything the DUT transmits and can send characters to the DUT.
// The scoreboard keeps the frame format in step with the DUT's UART_SETUP register.

interface udma_uart_if;
  logic dut_tx;         // DUT to testbench
  logic dut_rx = 1'b1;  // testbench to DUT

  // Frame format
  realtime     bit_time = 1us;
  int unsigned data_bits = 8;
  bit          parity_en = 1'b0;
  bit          two_stop = 1'b0;
  bit          tx_enabled = 1'b0;

  logic [7:0]  received [$];      // characters decoded from the DUT
  int unsigned frame_errors = 0;  // bad start, parity or stop bits

  bit          fault_rx = 1'b0;   // fault injection: corrupt characters sent to the DUT

  // Characters that the DUT dropped because its RX FIFO was full. udma_tb_top counts them from the
  // DUT's overflow flag.
  int unsigned overflows = 0;

  function automatic void frame_error(string msg);
    frame_errors++;
    $display("[%0t] ERROR UART: %s", $realtime, msg);
  endfunction

  // Send one character. Parity is even; bad_parity inverts it.
  task automatic send(input logic [7:0] data, input bit bad_parity);
    logic [7:0] value;
    logic       parity;
    value  = data ^ {7'b0, fault_rx};
    parity = bad_parity;
    dut_rx = 1'b0;
    #(bit_time);
    for (int unsigned i = 0; i < data_bits; i++) begin
      dut_rx = value[i[2:0]];
      parity ^= value[i[2:0]];
      #(bit_time);
    end
    if (parity_en) begin
      dut_rx = parity;
      #(bit_time);
    end
    dut_rx = 1'b1;
    #(bit_time);
    if (two_stop) #(bit_time);
  endtask

  // Decode one frame, starting from the falling edge of the start bit.
  task automatic receive_frame();
    logic [7:0] data;
    logic       parity;
    data   = '0;
    parity = 1'b0;
    #(bit_time / 2);
    if (dut_tx !== 1'b0) frame_error("start bit too short");
    for (int unsigned i = 0; i < data_bits; i++) begin
      #(bit_time);
      data[i[2:0]] = dut_tx;
      parity ^= dut_tx;
    end
    if (parity_en) begin
      #(bit_time);
      if (dut_tx !== parity) frame_error("wrong parity from DUT");
    end
    #(bit_time);
    if (dut_tx !== 1'b1) frame_error("missing stop bit");
    if (two_stop) begin
      #(bit_time);
      if (dut_tx !== 1'b1) frame_error("missing second stop bit");
    end
    received.push_back(data);
  endtask

  initial begin : monitor
    forever begin
      @(negedge dut_tx);
      if (tx_enabled) receive_frame();
    end
  end

endinterface
