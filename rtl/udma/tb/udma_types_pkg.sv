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
// Types shared by the interfaces and the testbench package.

package udma_types_pkg;

  typedef enum logic [1:0] {BusStart, BusStop, BusWrite, BusRead} bus_kind_e;

  typedef struct packed {
    bus_kind_e  kind;
    logic [7:0] data;
    logic       nack;  // level of the acknowledge bit
  } bus_item_t;

  // Each QSPI port has a flash on the chip select with the port's number, and a full-duplex SPI
  // device on this one.
  localparam logic [1:0] SpiDeviceCs = 2'd3;

  // Byte n of every frame that the SPI device sends.
  function automatic logic [7:0] spi_response(int unsigned n);
    return 8'(n * 29 + 195);
  endfunction

  // udma_subsystem's L2_ADDR_WIDTH (word address bits), as soc_domain sets it in the SoC.
  // Byte addresses, and so the channels' SADDR registers, have two more bits.
  localparam int unsigned L2AddrWidth = 17;
  localparam int unsigned L2ByteAddrWidth = L2AddrWidth + 2;
  localparam int unsigned L2Bytes = 1 << L2ByteAddrWidth;
  localparam logic [31:0] L2AddrMask = 32'(L2Bytes - 1);
  // L2 in the SoC memory map. The DUT keeps only the low L2ByteAddrWidth bits of an address.
  localparam logic [31:0] L2Base = 32'h1C00_0000;
  typedef logic [L2ByteAddrWidth-1:0] l2_addr_t;

  // L2 storage. It is a class because Verilator compares every variable of a virtual interface on
  // every time step, which is far too slow for an array of this size.
  class udma_l2_mem;
    logic [7:0] data [L2Bytes];
  endclass

endpackage
