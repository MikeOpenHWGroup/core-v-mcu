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
// SPI device that sends while it receives, for full-duplex transfers (modes 0 and 3, MSB first).
// It logs every byte it receives, and byte n of each frame that it sends is spi_response(n).

interface udma_spi_if
  import udma_types_pkg::*;
(
  input logic rst_n
);
  logic sclk;
  logic cs_n;
  logic mosi;
  logic miso = 1'b0;

  logic [7:0]  received [$];
  int unsigned frame_errors = 0;

  int unsigned bit_count = 0;  // bits received in this frame
  logic [7:0]  shift = '0;

  function automatic logic next_bit();
    logic [7:0] value;
    value = spi_response(bit_count / 8);
    return value[3'(7 - bit_count % 8)];
  endfunction

  always @(negedge cs_n) begin : select
    bit_count = 0;
    miso = next_bit();
  end

  // Both modes sample on the rising edge and change the output on the falling edge.
  always @(posedge sclk) if (rst_n && !cs_n) begin : sample
    shift = {shift[6:0], mosi};
    bit_count = bit_count + 1;
    if (bit_count % 8 == 0) received.push_back(shift);
  end

  always @(negedge sclk) if (!cs_n) miso = next_bit();

  always @(posedge cs_n) if (rst_n && bit_count % 8 != 0) begin : deselect
    frame_errors++;
    $display("[%0t] ERROR SPI: frame ended after %0d bits", $realtime, bit_count);
  end

endinterface
