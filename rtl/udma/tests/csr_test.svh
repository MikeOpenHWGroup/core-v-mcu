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
// Register access to all ten register blocks: reset values, read/write behavior, clock gating and
// peripheral reset. No data is transferred. Included by udma_tests_pkg.

class csr_test extends udma_test_base;

  localparam int unsigned NumSlots = NumPeriphs + 1;

  task run();
    env.sb.csr_mode = 1'b1;
    check_reset_values(1'b1);
    env.enable_clocks();
    check_reset_values(1'b0);
    check_known_differences();
    check_read_write();
    check_channels();
    check_qspi_datasize_race();
    check_filter_commit();
    check_clock_gating();
    check_peripheral_reset();
    check_unmapped_slots();
    env.wait_cycles(50);
  endtask

  task check_reg(reg_desc_t r, string what, logic [31:0] exp);
    logic [31:0] got;
    env.read_reg(r.slot, r.offset, got);
    check_eq({r.name, " ", what}, got, exp);
  endtask

  // Bits that can be written without starting something.
  function logic [31:0] safe_mask(reg_desc_t r);
    if (r.kind == RegRw && r.name.substr(r.name.len() - 4, r.name.len() - 1) == "_CFG") begin
      return r.rw_mask;  // EN and CLR act on the channel
    end
    if (r.name.substr(0, 3) == "UART" && r.offset == UartSetup) return ~32'h20;
    if (r.name == "CAM.CFG_GLOB") return 32'h7FFF_FFFF;  // EN is checked separately
    return 32'hFFFF_FFFF;
  endfunction

  // The control registers are read before the peripheral clocks are enabled.
  task check_reset_values(bit control);
    foreach (env.model.regs[i]) begin
      if ((env.model.regs[i].slot == 0) == control) begin
        check_reg(env.model.regs[i], "reset value", env.model.regs[i].reset);
      end
    end
  endtask

  // Behavior that the RTL is known not to implement. See the known-issues list.
  task check_known_differences();
    logic [31:0] got;
    check_known("EVENTS_UNDRIVEN", "unused event lines",
                {31'h0, |env.event_vif.dut_events[127:4*NumPeriphs]}, 32'h0);
    env.read_reg(0, CtrlCfgEvt, got);
    check_known("CFG_EVT_RESET", "REG_CFG_EVT reset", got, 32'h0001_0203);
    env.read_reg(IdCam + 1, RxCfg, got);
    check_known("CAM_DATASIZE_RESET", "RX_CFG.DATASIZE reset", {30'h0, got[2:1]}, 32'h2);
    env.write_reg(IdCam + 1, 7'h20, 32'h8000_0000);
    env.wait_cycles(50);
    env.read_reg(IdCam + 1, 7'h20, got);
    check_known("CAM_EN_READBACK", "CFG_GLOB", got, 32'h8000_0000);
    env.write_reg(IdCam + 1, 7'h20, 32'h0);
  endtask

  task check_read_write();
    logic [31:0] patterns [5];
    logic [31:0] value;
    reg_desc_t   r;
    patterns = '{32'hFFFF_FFFF, 32'h0000_0000, 32'hA5A5_A5A5, 32'h5A5A_5A5A, $urandom};
    foreach (env.model.regs[i]) begin
      r = env.model.regs[i];
      foreach (patterns[p]) begin
        value = patterns[p] & safe_mask(r);
        case (r.kind)
          RegRw: begin
            env.write_reg(r.slot, r.offset, value);
            // SDIO CLK_DIV.VALID clears itself after a clock domain crossing.
            env.wait_cycles(r.name == "SDIO.CLK_DIV" ? 60 : 5);
            check_reg(r, "readback", (r.reset & ~r.rw_mask) | (value & r.rw_mask));
          end
          RegRo, RegWo, RegAddr, RegSize: begin
            // Nothing is running, so these all still read as their reset value.
            env.write_reg(r.slot, r.offset, value);
            check_reg(r, "after write", r.reset);
          end
          default: ;
        endcase
      end
      if (r.kind != RegAction && r.kind != RegCommit) env.write_reg(r.slot, r.offset, r.reset);
      if (r.name == "CTRL.REG_CG") env.enable_clocks();
    end
  endtask

  // Start each channel with nothing to move, so that SADDR and SIZE can be read back, then
  // clear it. TX channels are stalled by withholding read grants from L2.
  task check_channels();
    foreach (env.model.regs[i]) begin
      if (env.model.regs[i].kind == RegAddr) check_channel(env.model.regs[i]);
    end
  endtask

  task check_channel(reg_desc_t r);
    logic [31:0] got, addr, size;
    logic [6:0]  cfg;
    cfg  = r.offset + 7'h8;
    addr = $urandom & 32'h001F_FFFC;
    addr[20:18] = 3'b101;  // use the upper address bits
    size = ($urandom & 32'h0007_FFFC) | 32'h0008_0000;
    env.l2_vif.hold_ro = 1'b1;
    env.write_reg(r.slot, r.offset, {8'h1C, 3'b0, addr[20:0]});
    env.write_reg(r.slot, r.offset + 7'h4, size);
    env.write_reg(r.slot, cfg, CfgEn | r.reset);
    env.wait_cycles(20);

    env.read_reg(r.slot, cfg, got);
    check_eq({r.name, ": EN while running"}, {31'h0, got[4]}, 32'h1);
    env.read_reg(r.slot, r.offset, got);
    check_position({r.name, ": current address"}, got, addr, 1'b1);
    if (is_i2c(r.slot)) check_known("I2C_WIDTH_DOC", {r.name, " width"}, got, got & 32'h0FFF);
    env.read_reg(r.slot, r.offset + 7'h4, got);
    check_position({r.name, ": bytes left"}, got, size, 1'b0);
    if (is_i2c(r.slot)) check_known("I2C_WIDTH_DOC", {r.name, " SIZE"}, got, got & 32'hFFFF);

    clear_channel(r, cfg);
    env.read_reg(r.slot, r.offset, got);
    check_eq({r.name, " after clear"}, got, 32'h0);
    env.read_reg(r.slot, r.offset + 7'h4, got);
    check_eq({r.name, " size after clear"}, got, 32'h0);

    drop_requests(r.slot - 1);
  endtask

  // Let stalled L2 reads finish while the peripheral is in reset, so that it ignores the data.
  // A QSPI would otherwise execute it as commands.
  task drop_requests(int unsigned id);
    env.write_reg(0, CtrlRst, 32'h1 << id);
    env.l2_vif.hold_ro = 1'b0;
    env.wait_cycles(50);
    env.write_reg(0, CtrlRst, 32'h0);
    env.wait_cycles(20);
  endtask

  // Change DATASIZE from 4 bytes to 1 and see how far the address moves before the channel stalls.
  // It must not matter whether EN is set in the same write or in a later one.
  task check_qspi_datasize_race();
    logic [31:0] one_write, two_writes;
    for (int unsigned id = IdQspi; id < IdI2c; id++) begin
      measure_advance(id, 1'b0, one_write);
      measure_advance(id, 1'b1, two_writes);
      check_known("QSPI_EN_RACE", $sformatf("QSPI%0d TX address advance", id - IdQspi), one_write,
                  two_writes);
    end
  endtask

  task measure_advance(int unsigned id, bit split, output logic [31:0] advance);
    logic [31:0] got;
    env.l2_vif.hold_ro = 1'b1;
    env.write_reg(id + 1, TxSaddr, 32'h1C00_2000);
    env.write_reg(id + 1, TxSize, 32'h100);
    env.write_reg(id + 1, TxCfg, 32'h4);
    if (split) env.write_reg(id + 1, TxCfg, 32'h0);
    env.write_reg(id + 1, TxCfg, CfgEn);
    env.wait_cycles(20);
    env.read_reg(id + 1, TxSaddr, got);
    advance = got - 32'h2000;
    env.write_reg(id + 1, TxCfg, 32'h40);
    drop_requests(id);
  endtask

  task reset_peripheral(int unsigned id);
    env.write_reg(0, CtrlRst, 32'h1 << id);
    env.wait_cycles(50);
    env.write_reg(0, CtrlRst, 32'h0);
    env.wait_cycles(20);
  endtask

  // A TX channel may already have issued a few beats before it stalled.
  function void check_position(string what, logic [31:0] got, logic [31:0] start, bit up);
    int moved;
    moved = up ? int'(got - start) : int'(start - got);
    check_count++;
    if (moved < 0 || moved > 16) begin
      tb_error($sformatf("%s: got 0x%08h, started at 0x%08h", what, got, start));
    end
  endfunction

  function bit is_i2c(int unsigned slot);
    return slot == IdI2c + 1 || slot == IdI2c + 2;
  endfunction

  // The User Manual puts CLR at bit 6 in every peripheral. I2C and SDIO use bit 5 instead.
  task clear_channel(reg_desc_t r, logic [6:0] cfg);
    logic [31:0] got;
    string       issue;
    issue = "";
    if (is_i2c(r.slot)) issue = "I2C_CLR_BIT";
    if (r.slot == IdSdio + 1) issue = "SDIO_CLR_BIT";
    env.write_reg(r.slot, cfg, 32'h40);
    env.wait_cycles(5);
    env.read_reg(r.slot, cfg, got);
    if (issue == "") begin
      check_eq({r.name, ": EN after CLR"}, {31'h0, got[4]}, 32'h0);
    end else begin
      check_known(issue, {r.name, ": EN after CLR"}, {31'h0, got[4]}, 32'h0);
      env.write_reg(r.slot, cfg, 32'h20);
      env.wait_cycles(5);
      env.read_reg(r.slot, cfg, got);
      check_eq({r.name, ": EN after RTL CLR bit"}, {31'h0, got[4]}, 32'h0);
      check_pending_writeback(r, cfg, issue);
    end
  endtask

  // Writing back a CFG value that was read with PENDING set must not clear the channel.
  task check_pending_writeback(reg_desc_t r, logic [6:0] cfg, string issue);
    logic [31:0] got;
    env.write_reg(r.slot, cfg, CfgEn);
    env.wait_cycles(5);
    env.write_reg(r.slot, cfg, CfgEn);  // queue a second transfer behind the first
    env.wait_cycles(5);
    env.read_reg(r.slot, cfg, got);
    check_eq({r.name, ": PENDING and EN"}, got & 32'h30, 32'h30);
    env.write_reg(r.slot, cfg, got);
    env.wait_cycles(5);
    env.read_reg(r.slot, cfg, got);
    check_known(issue, {r.name, ": EN after writing CFG back"}, {31'h0, got[4]}, 32'h1);
    env.write_reg(r.slot, cfg, 32'h60);  // clears with either CLR bit
    env.wait_cycles(5);
  endtask

  // Filter registers read back the values committed by the last start command.
  task check_filter_commit();
    logic [31:0] value [string];
    logic [31:0] got;
    reg_desc_t   r;
    for (int unsigned pass = 0; pass < 2; pass++) begin
      foreach (env.model.regs[i]) begin
        r = env.model.regs[i];
        if (r.kind == RegCommit) begin
          value[r.name] = (pass == 0) ? 32'hFFFF_FFFF : $urandom;
          env.write_reg(r.slot, r.offset, value[r.name]);
          check_reg(r, "before commit", r.reset);
        end
      end
      env.write_reg(IdFilter + 1, FilterCmd, 32'h1);
      env.wait_cycles(10);
      foreach (env.model.regs[i]) begin
        r = env.model.regs[i];
        if (r.kind == RegCommit) begin
          env.read_reg(r.slot, r.offset, got);
          if (r.name.substr(0, 11) == "FILTER.RX_CH") begin
            check_known("FILTER_RX_READBACK", r.name, got, value[r.name] & r.rw_mask);
          end else begin
            check_eq({r.name, " after commit"}, got, value[r.name] & r.rw_mask);
          end
        end
      end
      // Stop the filter and return its registers to their reset values.
      reset_peripheral(IdFilter);
    end
  endtask

  // A register in each peripheral whose bit 0 is plain read/write.
  // The filter has none: its registers only read back after a commit.
  function logic [6:0] scratch_offset(int unsigned id);
    case (id)
      IdUart, IdUart + 1: return UartIrqEn;
      IdQspi, IdQspi + 1: return RxCfg;
      IdI2c, IdI2c + 1:   return I2cSetup;
      IdSdio:             return 7'h40;  // CLK_DIV
      default:            return 7'h24;  // camera CFG_LL
    endcase
  endfunction

  // With its clock gated, a peripheral must ignore register writes.
  task check_clock_gating();
    logic [31:0] got;
    for (int unsigned id = 0; id < IdFilter; id++) begin
      env.write_reg(id + 1, scratch_offset(id), 32'h0);
      env.write_reg(0, CtrlCg, 32'h1FF & ~(32'h1 << id));
      env.wait_cycles(5);
      env.write_reg(id + 1, scratch_offset(id), 32'h1);
      env.write_reg(0, CtrlCg, 32'h1FF);
      env.wait_cycles(5);
      env.read_reg(id + 1, scratch_offset(id), got);
      check_eq($sformatf("peripheral %0d: write with clock gated", id), got & 32'h1, 32'h0);
    end
  endtask

  // REG_RST must reset the selected peripheral and no other.
  task check_peripheral_reset();
    logic [31:0] got;
    for (int unsigned id = 0; id < IdFilter; id++) begin
      for (int unsigned k = 0; k < IdFilter; k++) env.write_reg(k + 1, scratch_offset(k), 32'h1);
      env.write_reg(0, CtrlRst, 32'h1 << id);
      env.read_reg(0, CtrlRst, got);
      check_eq("REG_RST readback", got, 32'h1 << id);
      env.wait_cycles(20);
      env.write_reg(0, CtrlRst, 32'h0);
      env.wait_cycles(20);
      for (int unsigned k = 0; k < IdFilter; k++) begin
        env.read_reg(k + 1, scratch_offset(k), got);
        check_eq($sformatf("peripheral %0d after resetting %0d", k, id), got & 32'h1,
                 (k == id) ? 32'h0 : 32'h1);
      end
    end
  endtask

  task check_unmapped_slots();
    logic        timed_out;
    logic [31:0] got;
    for (int unsigned slot = NumSlots; slot < 32; slot++) begin
      env.probe_reg(slot, 7'h0, timed_out);
      check_known("UNMAPPED_HANG", $sformatf("slot %0d PREADY timeout", slot),
                  {31'h0, timed_out}, 32'h0);
    end
    env.read_reg(0, CtrlCg, got);
    check_eq("REG_CG after unmapped accesses", got, 32'h1FF);
  endtask
endclass
