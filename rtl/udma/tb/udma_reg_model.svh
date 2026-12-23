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
// Description of every implemented CSR. Included by udma_tb_pkg.
// Reset values and writable bits come from the User Manual, except where a comment says otherwise:
// there the model holds the RTL's value, and csr_test checks the manual's value as a known issue.

typedef enum {
  RegRw,      // reads back what was written, through rw_mask
  RegRo,      // read only
  RegWo,      // write only: always reads 0
  RegAddr,    // channel start address: reads the channel's current address
  RegSize,    // channel size: reads the channel's remaining bytes
  RegCommit,  // filter: reads back the values committed when the filter starts
  RegAction   // writing has side effects: only the reset value is checked generically
} reg_kind_e;

typedef struct {
  string       name;
  int unsigned slot;
  logic [6:0]  offset;
  reg_kind_e   kind;
  logic [31:0] reset;
  logic [31:0] rw_mask;
} reg_desc_t;

class udma_reg_model;
  reg_desc_t regs [$];

  function void add(string name, int unsigned slot, logic [6:0] offset, reg_kind_e kind,
                    logic [31:0] reset, logic [31:0] rw_mask);
    reg_desc_t r;
    r.name    = name;
    r.slot    = slot;
    r.offset  = offset;
    r.kind    = kind;
    r.reset   = reset;
    r.rw_mask = rw_mask;
    regs.push_back(r);
  endfunction

  // SADDR, SIZE and CFG of one channel. cfg_mask covers the plain read/write CFG bits.
  // The I2C chapter gives SADDR 11:0 and SIZE 15:0: see I2C_WIDTH_DOC.
  function void add_channel(string prefix, int unsigned slot, logic [6:0] base,
                            logic [31:0] cfg_reset, logic [31:0] cfg_mask);
    add({prefix, "_SADDR"}, slot, base, RegAddr, 0, L2AddrMask);
    add({prefix, "_SIZE"}, slot, base + 7'h4, RegSize, 0, 32'h000F_FFFF);
    add({prefix, "_CFG"}, slot, base + 7'h8, RegRw, cfg_reset, cfg_mask);
  endfunction

  function new();
    string n;
    // RTL value: one bit per peripheral. The manual gives REG_CG and REG_RST as 31:0.
    add("CTRL.REG_CG", 0, CtrlCg, RegRw, 0, 32'h1FF);
    add("CTRL.REG_CFG_EVT", 0, CtrlCfgEvt, RegRw, 0, 32'hFFFF_FFFF);
    add("CTRL.REG_RST", 0, CtrlRst, RegAction, 0, 32'h1FF);

    for (int unsigned i = 0; i < 2; i++) begin
      n = $sformatf("UART%0d.", i);
      add_channel({n, "RX"}, IdUart + i + 1, RxSaddr, 0, 32'h1);
      add_channel({n, "TX"}, IdUart + i + 1, TxSaddr, 0, 32'h1);
      add({n, "STATUS"}, IdUart + i + 1, UartStatus, RegRo, 0, 0);
      // RX_CLEAN_FIFO (bit 5) is self-clearing and blocks the other fields.
      add({n, "UART_SETUP"}, IdUart + i + 1, UartSetup, RegRw, 0, 32'hFFFF_031F);
      add({n, "ERROR"}, IdUart + i + 1, UartError, RegRo, 0, 0);
      add({n, "IRQ_EN"}, IdUart + i + 1, UartIrqEn, RegRw, 0, 32'h3);
      add({n, "VALID"}, IdUart + i + 1, UartValid, RegRo, 0, 0);
      add({n, "DATA"}, IdUart + i + 1, UartData, RegRo, 0, 0);
    end

    for (int unsigned i = 0; i < 2; i++) begin
      n = $sformatf("QSPI%0d.", i);
      add_channel({n, "RX"}, IdQspi + i + 1, RxSaddr, 32'h4, 32'h7);
      add_channel({n, "TX"}, IdQspi + i + 1, TxSaddr, 32'h4, 32'h7);
      add({n, "CMD_SADDR"}, IdQspi + i + 1, CmdSaddr, RegAddr, 0, L2AddrMask);
      add({n, "CMD_SIZE"}, IdQspi + i + 1, CmdSize, RegSize, 0, 32'h000F_FFFF);
      add({n, "CMD_CFG"}, IdQspi + i + 1, CmdCfg, RegRw, 32'h4, 32'h1);
      add({n, "STATUS"}, IdQspi + i + 1, QspiStatus, RegRo, 0, 0);
    end

    for (int unsigned i = 0; i < 2; i++) begin
      n = $sformatf("I2C%0d.", i);
      add_channel({n, "RX"}, IdI2c + i + 1, RxSaddr, 0, 32'h1);
      add_channel({n, "TX"}, IdI2c + i + 1, TxSaddr, 0, 32'h1);
      add({n, "STATUS"}, IdI2c + i + 1, I2cStatus, RegRo, 0, 0);
      add({n, "SETUP"}, IdI2c + i + 1, I2cSetup, RegRw, 0, 32'h1);
    end

    add_channel("SDIO.RX", IdSdio + 1, RxSaddr, 0, 32'h1);
    add_channel("SDIO.TX", IdSdio + 1, TxSaddr, 0, 32'h1);
    add("SDIO.CMD_OP", IdSdio + 1, 7'h20, RegWo, 0, 32'h0000_3F07);
    add("SDIO.CMD_ARG", IdSdio + 1, 7'h24, RegWo, 0, 32'hFFFF_FFFF);
    add("SDIO.DATA_SETUP", IdSdio + 1, 7'h28, RegWo, 0, 32'h03FF_FF07);
    add("SDIO.START", IdSdio + 1, 7'h2C, RegAction, 0, 0);
    add("SDIO.RSP0", IdSdio + 1, 7'h30, RegRo, 0, 0);
    add("SDIO.RSP1", IdSdio + 1, 7'h34, RegRo, 0, 0);
    add("SDIO.RSP2", IdSdio + 1, 7'h38, RegRo, 0, 0);
    add("SDIO.RSP3", IdSdio + 1, 7'h3C, RegRo, 0, 0);
    // CLK_DIV.VALID (bit 8) clears itself once the divider accepts the new value.
    add("SDIO.CLK_DIV", IdSdio + 1, 7'h40, RegRw, 0, 32'hFF);
    add("SDIO.STATUS", IdSdio + 1, 7'h44, RegRo, 0, 0);

    // RTL value: RX_CFG.DATASIZE resets to 0; manual says 2: see CAM_DATASIZE_RESET.
    add_channel("CAM.RX", IdCam + 1, RxSaddr, 0, 32'h7);
    // RTL value: CFG_GLOB.EN (bit 31) always reads 0; manual says RW: see CAM_EN_READBACK.
    add("CAM.CFG_GLOB", IdCam + 1, 7'h20, RegRw, 0, 32'h7FFF_FFFF);
    add("CAM.CFG_LL", IdCam + 1, 7'h24, RegRw, 0, 32'hFFFF_FFFF);
    add("CAM.CFG_UR", IdCam + 1, 7'h28, RegRw, 0, 32'hFFFF_FFFF);
    add("CAM.CFG_SIZE", IdCam + 1, 7'h2C, RegRw, 0, 32'hFFFF_FFFF);
    add("CAM.CFG_FILTER", IdCam + 1, 7'h30, RegRw, 0, 32'hFFFF_FFFF);
    add("CAM.VSYNC_POLARITY", IdCam + 1, 7'h34, RegRw, 0, 32'h1);

    // The filter is not in the manual. These values come from FILTER_reference.xlsx.
    // The RX_CH registers read back wrongly in the RTL: see FILTER_RX_READBACK.
    for (int unsigned i = 0; i < 2; i++) begin
      n = $sformatf("FILTER.TX_CH%0d_", i);
      add({n, "ADD"}, IdFilter + 1, 7'(i * 'h14), RegCommit, 0, L2AddrMask);
      add({n, "CFG"}, IdFilter + 1, 7'(i * 'h14 + 'h04), RegCommit, 0, 32'h0000_0303);
      add({n, "LEN0"}, IdFilter + 1, 7'(i * 'h14 + 'h08), RegCommit, 0, 32'h000F_FFFF);
      add({n, "LEN1"}, IdFilter + 1, 7'(i * 'h14 + 'h0C), RegCommit, 0, 32'h000F_FFFF);
      add({n, "LEN2"}, IdFilter + 1, 7'(i * 'h14 + 'h10), RegCommit, 0, 32'h000F_FFFF);
    end
    add("FILTER.RX_CH_ADD", IdFilter + 1, 7'h28, RegCommit, 0, L2AddrMask);
    add("FILTER.RX_CH_CFG", IdFilter + 1, 7'h2C, RegCommit, 0, 32'h0000_0303);
    add("FILTER.RX_CH_LEN0", IdFilter + 1, 7'h30, RegCommit, 0, 32'h0000_FFFF);
    add("FILTER.RX_CH_LEN1", IdFilter + 1, 7'h34, RegCommit, 0, 32'h0000_FFFF);
    add("FILTER.RX_CH_LEN2", IdFilter + 1, 7'h38, RegCommit, 0, 32'h0000_FFFF);
    add("FILTER.AU_CFG", IdFilter + 1, 7'h3C, RegCommit, 0, 32'h001F_0F03);
    add("FILTER.AU_REG0", IdFilter + 1, 7'h40, RegCommit, 0, 32'hFFFF_FFFF);
    add("FILTER.AU_REG1", IdFilter + 1, 7'h44, RegCommit, 0, 32'hFFFF_FFFF);
    add("FILTER.BINCU_TH", IdFilter + 1, 7'h48, RegCommit, 0, 32'hFFFF_FFFF);
    add("FILTER.BINCU_CNT", IdFilter + 1, 7'h4C, RegCommit, 0, 32'h800F_FFFF);
    add("FILTER.BINCU_SETUP", IdFilter + 1, 7'h50, RegCommit, 0, 32'h3);
    add("FILTER.BINCU_VAL", IdFilter + 1, 7'h54, RegRo, 0, 0);
    add("FILTER.FILT", IdFilter + 1, 7'h58, RegCommit, 0, 32'hF);
    add("FILTER.FILT_CMD", IdFilter + 1, FilterCmd, RegAction, 0, 0);
    add("FILTER.STATUS", IdFilter + 1, 7'h60, RegAction, 0, 0);
  endfunction
endclass
