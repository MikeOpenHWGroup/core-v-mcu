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
// L2 memory behind the uDMA read-only (TX) and write-only (RX) ports.
//
// Grants are randomly delayed. Read data always follows the grant by exactly one cycle:
// udma_tx_channels tracks a single outstanding response, so it needs this fixed latency.

interface udma_l2_if
  import udma_types_pkg::*;
(
  input logic clk,
  input logic rst_n
);
  localparam realtime Skew = 1ns;

  // Read-only port
  logic        ro_req;
  logic        ro_wen;
  logic        ro_gnt;
  logic [31:0] ro_addr;
  logic [3:0]  ro_be;
  logic        ro_rvalid = 1'b0;
  logic [31:0] ro_rdata = '0;

  // Write-only port
  logic        wo_req;
  logic        wo_wen;
  logic        wo_gnt;
  logic [31:0] wo_addr;
  logic [31:0] wo_wdata;
  logic [3:0]  wo_be;
  logic        wo_rvalid = 1'b0;

  udma_l2_mem mem = new();

  // Grant control
  int unsigned grant_percent = 70;
  bit          hold_ro = 1'b0;  // withhold every read grant
  bit          hold_wo = 1'b0;  // withhold every write grant
  logic        allow_ro = 1'b0;
  logic        allow_wo = 1'b0;

  // Fault injection
  bit fault_rdata = 1'b0;  // corrupt data returned to the DUT
  bit fault_wdata = 1'b0;  // corrupt data written by the DUT

  // Protocol errors are counted here and collected by the scoreboard.
  int unsigned protocol_errors = 0;

  assign ro_gnt = ro_req & allow_ro;
  assign wo_gnt = wo_req & allow_wo;

  always @(posedge clk) begin : grant_gen
    allow_ro <= #(Skew) ($urandom_range(99) < grant_percent) && !hold_ro;
    allow_wo <= #(Skew) ($urandom_range(99) < grant_percent) && !hold_wo;
  end

  function automatic logic [31:0] read_word(l2_addr_t addr);
    l2_addr_t base;
    base = {addr[L2ByteAddrWidth-1:2], 2'b00};
    return {mem.data[base + 3], mem.data[base + 2], mem.data[base + 1], mem.data[base]};
  endfunction

  function automatic void protocol_error(string msg);
    protocol_errors++;
    $display("[%0t] ERROR L2: %s", $realtime, msg);
  endfunction

  always @(posedge clk) begin : memory
    ro_rvalid <= #(Skew) ro_req & ro_gnt;
    wo_rvalid <= #(Skew) wo_req & wo_gnt;
    if (ro_req && ro_gnt) begin
      ro_rdata <= #(Skew) read_word(ro_addr[L2ByteAddrWidth-1:0]) ^ {31'b0, fault_rdata};
    end
    if (wo_req && wo_gnt) begin
      for (int i = 0; i < 4; i++) begin
        if (wo_be[i]) begin
          mem.data[{wo_addr[L2ByteAddrWidth-1:2], 2'(i)}] =
              wo_wdata[8*i +: 8] ^ {7'b0, fault_wdata};
        end
      end
    end
  end

  // A request must stay up, with a stable payload, until granted.
  logic        prev_ro_wait = 1'b0;
  logic [31:0] prev_ro_addr = '0;
  logic        prev_wo_wait = 1'b0;
  logic [67:0] prev_wo = '0;

  always @(posedge clk) begin : protocol_checks
    if (!rst_n) begin
      prev_ro_wait <= 1'b0;
      prev_wo_wait <= 1'b0;
    end else begin
      if (ro_req) begin
        if (ro_addr[31:L2ByteAddrWidth] != L2Base[31:L2ByteAddrWidth]) begin
          protocol_error("read address outside L2");
        end
        if (ro_addr[1:0] != 2'b00) protocol_error("unaligned read address");
        if (!ro_wen) protocol_error("read port requests a write");
      end
      if (wo_req) begin
        if (wo_addr[31:L2ByteAddrWidth] != L2Base[31:L2ByteAddrWidth]) begin
          protocol_error("write address outside L2");
        end
        if (wo_addr[1:0] != 2'b00) protocol_error("unaligned write address");
        if (wo_wen) protocol_error("write port requests a read");
      end
      if (prev_ro_wait) begin
        if (!ro_req) protocol_error("read request dropped before grant");
        else if (ro_addr != prev_ro_addr) protocol_error("read address not stable");
      end
      if (prev_wo_wait) begin
        if (!wo_req) protocol_error("write request dropped before grant");
        else if ({wo_addr, wo_wdata, wo_be} != prev_wo) protocol_error("write payload not stable");
      end
      prev_ro_wait <= ro_req & ~ro_gnt;
      prev_ro_addr <= ro_addr;
      prev_wo_wait <= wo_req & ~wo_gnt;
      prev_wo      <= {wo_addr, wo_wdata, wo_be};
    end
  end

endinterface
