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
// Testbench package: address map, reporting, register model, scoreboard and environment.

package udma_tb_pkg;

  import udma_types_pkg::*;

  typedef logic [7:0] byte_q_t [$];
  typedef logic [31:0] word_q_t [$];

  // Peripheral IDs, in the order used by udma_subsystem. The APB slot is the ID plus one,
  // because slot 0 holds the uDMA control registers.
  localparam int unsigned IdUart = 0;
  localparam int unsigned IdQspi = 2;
  localparam int unsigned IdI2c = 4;
  localparam int unsigned IdSdio = 6;
  localparam int unsigned IdCam = 7;
  localparam int unsigned IdFilter = 8;
  localparam int unsigned NumPeriphs = 9;
  localparam int unsigned NumEvents = 128;

  // Register offsets
  localparam logic [6:0] CtrlCg = 7'h00;
  localparam logic [6:0] CtrlCfgEvt = 7'h04;
  localparam logic [6:0] CtrlRst = 7'h08;

  localparam logic [6:0] RxSaddr = 7'h00;
  localparam logic [6:0] RxSize = 7'h04;
  localparam logic [6:0] RxCfg = 7'h08;
  localparam logic [6:0] TxSaddr = 7'h10;
  localparam logic [6:0] TxSize = 7'h14;
  localparam logic [6:0] TxCfg = 7'h18;
  localparam logic [6:0] CmdSaddr = 7'h20;
  localparam logic [6:0] CmdSize = 7'h24;
  localparam logic [6:0] CmdCfg = 7'h28;

  localparam logic [6:0] UartStatus = 7'h20;
  localparam logic [6:0] UartSetup = 7'h24;
  localparam logic [6:0] UartError = 7'h28;
  localparam logic [6:0] UartIrqEn = 7'h2C;
  localparam logic [6:0] UartValid = 7'h30;
  localparam logic [6:0] UartData = 7'h34;
  localparam logic [6:0] QspiStatus = 7'h30;
  localparam logic [6:0] I2cStatus = 7'h20;
  localparam logic [6:0] I2cSetup = 7'h24;
  localparam logic [6:0] FilterCmd = 7'h5C;

  localparam logic [31:0] CfgEn = 32'h10;

  // --------------------------------------------------------------------------------------------
  // Reporting
  // --------------------------------------------------------------------------------------------
  int unsigned error_count = 0;
  int unsigned check_count = 0;

  string       known_issue_text [string];   // the known-issues list
  int unsigned known_issue_hits [string];   // mismatches seen
  int unsigned known_issue_clean [string];  // checks that unexpectedly passed

  function automatic void tb_error(string msg);
    error_count++;
    if (error_count <= 50) $display("[%0t] ERROR: %s", $realtime, msg);
  endfunction

  // Errors from the checks inside the DUT. Until the reset sequence is over, the random power-up
  // values can look like activity.
  bit reset_done = 1'b0;

  function automatic void dut_error(string msg);
    if (reset_done) tb_error(msg);
  endfunction

  function automatic void tb_info(string msg);
    $display("[%0t] %s", $realtime, msg);
  endfunction

  function automatic void check_eq(string what, logic [31:0] got, logic [31:0] exp);
    check_count++;
    if (got !== exp) tb_error($sformatf("%s: got 0x%08h, expected 0x%08h", what, got, exp));
  endfunction

  // "Manual" is the CORE-V-MCU User Manual, the only reference for CSR behavior.
  function automatic void init_known_issues();
    known_issue_text["I2C_CLR_BIT"] =
        "I2C RX_CFG/TX_CFG: CLR is bit 6 in the manual but bit 5 (PENDING) in the RTL";
    known_issue_text["SDIO_CLR_BIT"] =
        "SDIO RX_CFG/TX_CFG: CLR is bit 6 in the manual but bit 5 (PENDING) in the RTL";
    known_issue_text["UNMAPPED_HANG"] =
        "APB access to an unmapped uDMA slot never gets PREADY";
    known_issue_text["CFG_EVT_RESET"] =
        "UDMA_CFG_EVT resets to 0; the reset values in the manual are 0, 1, 2 and 3";
    known_issue_text["I2C_WIDTH_DOC"] =
        "I2C SADDR and SIZE are wider in the RTL than the manual's 12 and 16 bits";
    known_issue_text["FILTER_RX_READBACK"] =
        "Filter RX_CH registers read back a single bit of the committed value";
    known_issue_text["CAM_DATASIZE_RESET"] =
        "Camera RX_CFG.DATASIZE resets to 0; the reset value in the manual is 2";
    known_issue_text["CAM_EN_READBACK"] =
        "Camera CFG_GLOB.EN is RW in the manual but always reads 0";
    known_issue_text["QSPI_EN_RACE"] =
        "QSPI TX_CFG: the first beat uses the old DATASIZE if EN is set in the same write";
    known_issue_text["EVENTS_UNDRIVEN"] =
        "events_o[127:36] has no driver in udma_subsystem";
  endfunction

  // Check behavior that the RTL is known not to meet.
  // A mismatch is reported without failing the test.
  function automatic void check_known(string id, string what, logic [31:0] got, logic [31:0] exp);
    check_count++;
    if (!known_issue_text.exists(id)) begin
      tb_error({"no such known issue: ", id});
    end else if (got !== exp) begin
      if (!known_issue_hits.exists(id)) known_issue_hits[id] = 0;
      known_issue_hits[id]++;
      tb_info($sformatf("known issue %s: %s: got 0x%08h, expected 0x%08h", id, what, got, exp));
    end else begin
      if (!known_issue_clean.exists(id)) known_issue_clean[id] = 0;
      known_issue_clean[id]++;
    end
  endfunction

  function automatic void report(string test_name);
    foreach (known_issue_hits[id]) begin
      $display("KNOWN_ISSUE %s: %s (%0d mismatches)", id, known_issue_text[id],
               known_issue_hits[id]);
    end
    foreach (known_issue_clean[id]) begin
      if (!known_issue_hits.exists(id)) begin
        $display("NOTE: known issue %s no longer occurs; remove it from the list", id);
      end
    end
    $display("%s %s: %0d checks, %0d errors", error_count == 0 ? "TEST_PASS" : "TEST_FAIL",
             test_name, check_count, error_count);
  endfunction

  `include "udma_reg_model.svh"
  `include "udma_scoreboard.svh"
  `include "udma_env.svh"

endpackage
