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
// APB bus with a built-in requester. Outputs change Skew after the clock edge, because the DUT
// registers run on gated versions of this clock.

interface udma_tb_apb_if (
  input logic clk,
  input logic rst_n
);
  localparam realtime Skew = 1ns;
  localparam int unsigned TimeoutCycles = 200;

  logic [11:0] paddr = '0;
  logic [31:0] pwdata = '0;
  logic        pwrite = 1'b0;
  logic        psel = 1'b0;
  logic        penable = 1'b0;
  logic [31:0] prdata;
  logic        pready;
  logic        pslverr;

  // Fault injection: flip bit 0 of the read data seen by the testbench.
  bit          fault_rdata = 1'b0;

  // One APB transfer. timed_out is set, and the transfer abandoned, if PREADY never rises.
  task automatic transfer(input logic [11:0] addr, input logic write, input logic [31:0] wdata,
                          output logic [31:0] rdata, output logic timed_out);
    int unsigned cycles;
    cycles    = 0;
    timed_out = 1'b0;
    @(posedge clk);
    #(Skew);
    paddr   = addr;
    pwrite  = write;
    pwdata  = wdata;
    psel    = 1'b1;
    penable = 1'b0;
    @(posedge clk);
    #(Skew);
    penable = 1'b1;
    forever begin
      @(posedge clk);
      if (pready) break;
      cycles++;
      if (cycles == TimeoutCycles) begin
        timed_out = 1'b1;
        break;
      end
    end
    rdata = prdata ^ {31'b0, fault_rdata};
    #(Skew);
    psel    = 1'b0;
    penable = 1'b0;
  endtask

endinterface
