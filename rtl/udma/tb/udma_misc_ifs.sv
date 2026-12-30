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
// Small helper interfaces.

// Backdoor read access to a flash model's memory array. The top level connects peek_data.
interface udma_flash_if;
  logic [23:0] peek_addr = '0;
  logic [7:0]  peek_data;
  bit          fault_io = 1'b0;  // fault injection: invert IO1 on its way to the DUT

  task automatic peek(input logic [23:0] addr, output logic [7:0] data);
    peek_addr = addr;
    #1ps;
    data = peek_data;
  endtask
endinterface

// Event lines from the DUT, and the event IDs that the SoC's event controller sends to it.
interface udma_event_if (
  input logic clk,
  input logic rst_n
);
  logic [127:0] dut_events;
  bit           fault_drop = 1'b0;   // fault injection: hide every event
  bit           fault_extra = 1'b0;  // fault injection: one spurious event on line 127
  logic [127:0] events;

  logic         id_valid = 1'b0;
  logic [7:0]   id = '0;

  task automatic send_id(input logic [7:0] value);
    @(posedge clk);
    #1ps;
    id       = value;
    id_valid = 1'b1;
    @(posedge clk);
    #1ps;
    id_valid = 1'b0;
  endtask

  assign events = (fault_drop ? '0 : dut_events) | {fault_extra, 127'b0};
endinterface
