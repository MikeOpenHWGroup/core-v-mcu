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
// QSPI reads and writes of a serial flash on both instances, single and quad.
// Included by udma_tests_pkg.

class qspi_test extends udma_test_base;

  // The flash's program, erase and status-register times, with margin.
  localparam int unsigned FlashWaitCycles = 2500;

  task run();
    env.enable_clocks();
    fork
      run_port(0);
      run_port(1);
    join
    stalled_l2();
    env.wait_idle(20000);
  endtask

  // The receive FIFO fills while L2 accepts no writes, so the SPI clock must stop. The hold is long
  // enough for the rest of each transfer to arrive if it does not.
  task stalled_l2();
    logic [31:0] cfg;
    logic [23:0] addr;
    for (int unsigned mode3 = 0; mode3 < 2; mode3++) begin
      cfg  = udma_env::qspi_cfg(2, mode3[0]);
      addr = {8'($urandom), 8'($urandom), 8'h00};
      fork
        program_page(0, cfg, addr, 256, QspiPacked, 1'b1, 0);
        program_page(1, cfg, addr, 256, QspiPacked, 1'b1, 0);
      join
      fork
        hold_l2_writes(12000);
        read_data(0, cfg, addr, 256, QspiPacked, 1'b1, 0);
        read_data(1, cfg, addr, 256, QspiPacked, 1'b1, 0);
      join
      fork
        hold_l2_writes(30000);
        full_duplex(0, cfg, 128, QspiPacked, 0);
        full_duplex(1, cfg, 128, QspiPacked, 0);
      join
      // Slow reads and writes: either direction can make the other wait.
      env.l2_vif.grant_percent = 2;
      fork
        full_duplex(0, cfg, 64, QspiPacked, 0);
        full_duplex(1, cfg, 64, QspiPacked, 0);
      join
      env.l2_vif.grant_percent = 70;
    end
  endtask

  task hold_l2_writes(int unsigned cycles);
    env.l2_vif.hold_wo = 1'b1;
    env.wait_cycles(cycles);
    env.l2_vif.hold_wo = 1'b0;
  endtask

  task run_port(int i);
    logic [31:0] cfg;
    logic [23:0] addr;
    for (int unsigned mode3 = 0; mode3 < 2; mode3++) begin
      cfg = udma_env::qspi_cfg($urandom_range(6, 2), mode3[0]);
      read_register(i, cfg, 8'h9F, 3);  // device ID
      set_quad_enable(i, cfg);

      // Single lane, four bytes per L2 access
      addr = {8'($urandom), 8'($urandom), 8'h00};
      program_page(i, cfg, addr, 64, QspiPacked, 1'b0, 0);
      read_data(i, cfg, addr, 64, QspiPacked, 1'b0, 0);
      // Single lane, one byte per L2 access: odd length and unaligned buffer
      addr = {8'($urandom), 8'($urandom), 8'h21};
      program_page(i, cfg, addr, 13, QspiBytes, 1'b0, 3);
      read_data(i, cfg, addr, 13, QspiBytes, 1'b0, 1);
      // Four lanes
      addr = {8'($urandom), 8'($urandom), 8'h00};
      program_page(i, cfg, addr, 256, QspiPacked, 1'b1, 0);
      read_data(i, cfg, addr, 256, QspiPacked, 1'b1, 0);
      read_data(i, cfg, addr + 24'd5, 7, QspiBytes, 1'b1, 2);
      // Unaligned 32-bit accesses, which the uDMA splits in two
      read_data(i, cfg, addr, 32, QspiPacked, 1'b1, 1);

      full_duplex(i, cfg, 64, QspiPacked, 0);
      full_duplex(i, cfg, 13, QspiBytes, 1);

      erase_sector(i, cfg, addr);
      read_data(i, cfg, addr, 16, QspiPacked, 1'b0, 0);
    end
  endtask

  task read_register(int i, logic [31:0] cfg, logic [7:0] op, int unsigned n);
    word_q_t body;
    byte_q_t none;
    body.push_back(udma_env::qspi_send({8'h0, op}, 8));
    body.push_back(udma_env::qspi_data(4'h7, 1'b0, QspiBytes, n));
    env.qspi_frame(i, cfg, body, none, n, QspiBytes, 0);
  endtask

  task write_enable(int i, logic [31:0] cfg);
    word_q_t body;
    byte_q_t none;
    body.push_back(udma_env::qspi_send(16'h0006, 8));
    env.qspi_frame(i, cfg, body, none, 0, QspiPacked, 0);
    read_register(i, cfg, 8'h05, 1);
  endtask

  task set_quad_enable(int i, logic [31:0] cfg);
    word_q_t body;
    byte_q_t none;
    write_enable(i, cfg);
    body.push_back(udma_env::qspi_send(16'h0001, 8));
    body.push_back(udma_env::qspi_send(16'h0002, 16));
    env.qspi_frame(i, cfg, body, none, 0, QspiPacked, 0);
    env.wait_cycles(FlashWaitCycles);
    read_register(i, cfg, 8'h35, 1);
  endtask

  function void push_address(ref word_q_t body, input logic [23:0] addr);
    body.push_back(udma_env::qspi_send({8'h0, addr[23:16]}, 8));
    body.push_back(udma_env::qspi_send(addr[15:0], 16));
  endfunction

  task program_page(int i, logic [31:0] cfg, logic [23:0] addr, int unsigned n,
                    qspi_layout_e layout, bit quad, int unsigned misalign);
    word_q_t body;
    write_enable(i, cfg);
    body.push_back(udma_env::qspi_send(quad ? 16'h32 : 16'h02, 8));
    push_address(body, addr);
    body.push_back(udma_env::qspi_data(4'h6, quad, layout, n));
    env.qspi_frame(i, cfg, body, udma_env::random_bytes(n), 0, layout, misalign);
    env.wait_cycles(FlashWaitCycles);
    read_register(i, cfg, 8'h05, 1);
  endtask

  task read_data(int i, logic [31:0] cfg, logic [23:0] addr, int unsigned n,
                 qspi_layout_e layout, bit quad, int unsigned misalign);
    word_q_t body;
    byte_q_t none;
    body.push_back(udma_env::qspi_send(quad ? 16'h6B : 16'h03, 8));
    push_address(body, addr);
    if (quad) body.push_back(udma_env::qspi_dummy(8));
    body.push_back(udma_env::qspi_data(4'h7, quad, layout, n));
    env.qspi_frame(i, cfg, body, none, n, layout, misalign);
  endtask

  // Send and receive n bytes at the same time, with the SPI device.
  task full_duplex(int i, logic [31:0] cfg, int unsigned n, qspi_layout_e layout,
                   int unsigned misalign);
    word_q_t body;
    body.push_back(udma_env::qspi_data(4'hC, 1'b0, layout, n));
    env.qspi_frame(i, cfg, body, udma_env::random_bytes(n), n, layout, misalign,
                   int'(udma_types_pkg::SpiDeviceCs));
  endtask

  task erase_sector(int i, logic [31:0] cfg, logic [23:0] addr);
    word_q_t body;
    byte_q_t none;
    write_enable(i, cfg);
    body.push_back(udma_env::qspi_send(16'h20, 8));
    push_address(body, addr);
    env.qspi_frame(i, cfg, body, none, 0, QspiPacked, 0);
    env.wait_cycles(FlashWaitCycles);
  endtask
endclass
