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
// Assisted-by: Anthropic Claude Opus 5.6
//
// Every QSPI command and its settings, on both instances. The SPI device answers on the chip
// selects without a flash. It supports all SPI modes, word sizes and bit orders, which a flash does
// not. Included by udma_tests_pkg.

class qspi_cmd_test extends udma_test_base;

  local byte_q_t none;  // stays empty: no data to send from L2

  task run();
    env.enable_clocks();
    fork
      run_port(0);
      run_port(1);
    join
    fork
      long_transfer(0, SpiRxData);
      long_transfer(1, SpiTxData);
    join
    for (int unsigned line = 0; line < 4; line++) wait_for_event(line);
    env.wait_idle(20000);
  endtask

  task run_port(int i);
    env.qspi_check_status(i);  // after reset
    modes_and_clocks(i);
    word_formats(i);
    partial_accesses(i);
    short_commands(i);
    chip_select_wait(i);
    end_of_transfer(i);
    waits(i);
    loops(i);
    checks(i);
    poll(i);
    channel_setup(i);
    register_writes(i);
  endtask

  // A chip select of port i that has no flash
  function int device_cs(int i);
    return (i + $urandom_range(3, 1)) % 4;
  endfunction

  function logic [31:0] random_cfg();
    return udma_env::qspi_cfg($urandom_range(3, 0), $urandom_range(3, 0));
  endfunction

  // Every SPI mode with dividers at and near the ends of the range. The monitor checks the period.
  task modes_and_clocks(int i);
    int unsigned dividers [6] = '{0, 1, 2, 7, 8, 255};
    for (int unsigned mode = 0; mode < 4; mode++) begin
      foreach (dividers[k]) begin
        transfer(i, udma_env::qspi_cfg(dividers[k], mode), device_cs(i), SpiFullDupl, 1'b0, 1'b0, 8,
                 1, 2);
      end
    end
  endtask

  // Every kind of word that TX_DATA, RX_DATA and FULL_DUPL can carry
  task word_formats(int i);
    spi_cmd_e ops [3] = '{SpiTxData, SpiRxData, SpiFullDupl};
    foreach (ops[k]) begin
      for (int unsigned quad = 0; quad < (ops[k] == SpiFullDupl ? 1 : 2); quad++) begin
        for (int unsigned lsb_first = 0; lsb_first < 2; lsb_first++) begin
          for (int unsigned bits = 8; bits <= 32; bits *= 2) begin
            for (int unsigned per_beat = 1; per_beat * bits <= 32; per_beat *= 2) begin
              transfer(i, random_cfg(), device_cs(i), ops[k], quad[0], lsb_first[0], bits,
                       per_beat, per_beat * $urandom_range(5, 1));
            end
          end
        end
      end
    end
    // More words than an 8-bit counter can hold, and then more than a 12-bit one
    transfer(i, random_cfg(), device_cs(i), SpiRxData, 1'b1, 1'b0, 8, 4, 300);
    transfer(i, random_cfg(), device_cs(i), SpiTxData, 1'b1, 1'b0, 8, 4, 300);
    transfer(i, udma_env::qspi_cfg(0, 0), device_cs(i), SpiFullDupl, 1'b0, 1'b0, 8, 4, 5000);
  endtask

  // The largest SIZE, 65536 words. It takes the most time, so only once.
  task long_transfer(int i, spi_cmd_e op);
    transfer(i, udma_env::qspi_cfg(0, 0), device_cs(i), op, 1'b1, 1'b0, 8, 4, 65536);
  endtask

  // One frame with one data command. shorter makes the last L2 access that many bytes shorter than
  // the others. The QSPI then sends fewer words. It must still receive whole accesses, so a
  // receiving channel gets a smaller SIZE instead.
  task transfer(int i, logic [31:0] cfg, int cs, spi_cmd_e op, bit quad, bit lsb_first,
                int unsigned bits, int unsigned per_beat, int unsigned words,
                int unsigned shorter = 0, int unsigned cmd_misalign = 0);
    word_q_t     cmds;
    int unsigned beat, bytes;
    beat  = per_beat * bits / 8;
    bytes = words * bits / 8;
    if (op == SpiTxData) begin
      bytes -= shorter;
      words  = bytes * 8 / bits;
    end
    cmds.push_back(cfg);
    cmds.push_back(udma_env::qspi_sot(cs));
    cmds.push_back(udma_env::qspi_words(op, quad, lsb_first, bits, per_beat, words));
    cmds.push_back(udma_env::qspi_eot());
    env.qspi_run(i, cmds, (op == SpiRxData) ? none : udma_env::random_bytes(bytes),
                 (op == SpiTxData) ? 0 : bytes - shorter, beat, $urandom_range(3, 0),
                 cmd_misalign);
  endtask

  // TX_DATA that ends partway through an L2 access: its number of words is not a multiple of
  // WORD_PER_TRANSF. The next command must start with a new access, in the same frame and in the
  // next one.
  task partial_accesses(int i);
    spi_cmd_e    next_ops [3] = '{SpiSendCmd, SpiRxData, SpiFullDupl};
    word_q_t     cmds;
    int unsigned bits;
    for (int unsigned per_beat = 2; per_beat <= 4; per_beat *= 2) begin
      for (int unsigned words = 1; words < 2 * per_beat; words++) begin
        if (words % per_beat == 0) continue;
        foreach (next_ops[k]) begin
          bits = (per_beat == 2 && $urandom_range(1, 0) == 1) ? 16 : 8;
          cmds.delete();
          cmds.push_back(random_cfg());
          cmds.push_back(udma_env::qspi_sot(device_cs(i)));
          cmds.push_back(udma_env::qspi_words(SpiTxData, 1'($urandom), 1'($urandom), bits,
                                              per_beat, words));
          if (next_ops[k] == SpiSendCmd) begin
            cmds.push_back(udma_env::qspi_send(16'($urandom), 16));
          end else if (next_ops[k] == SpiRxData) begin
            cmds.push_back(udma_env::qspi_words(SpiRxData, 1'($urandom), 1'($urandom), bits,
                                                per_beat, per_beat));
          end
          cmds.push_back(udma_env::qspi_eot());
          env.qspi_run(i, cmds, udma_env::random_bytes(words * bits / 8),
                       (next_ops[k] == SpiRxData) ? per_beat * bits / 8 : 0, per_beat * bits / 8,
                       $urandom_range(3, 0));
          // FULL_DUPL needs its own data from L2, so it follows in the next frame.
          if (next_ops[k] == SpiFullDupl) begin
            transfer(i, random_cfg(), device_cs(i), SpiFullDupl, 1'b0, 1'b0, bits, per_beat,
                     per_beat);
          end
        end
      end
    end
  endtask

  // SEND_CMD and DUMMY. A dummy command of one clock is UNDEFINED.
  task short_commands(int i);
    int unsigned dummies [3] = '{2, 8, 32};
    word_q_t     cmds;
    foreach (dummies[k]) begin
      cmds.delete();
      cmds.push_back(random_cfg());
      cmds.push_back(udma_env::qspi_sot(device_cs(i)));
      cmds.push_back(udma_env::qspi_send(16'($urandom), 8, 1'b0));
      cmds.push_back(udma_env::qspi_send(16'($urandom), 16, 1'b0));
      cmds.push_back(udma_env::qspi_send(16'($urandom), 8, 1'b1));
      cmds.push_back(udma_env::qspi_send(16'($urandom), 16, 1'b1));
      cmds.push_back(udma_env::qspi_dummy(dummies[k]));
      cmds.push_back(udma_env::qspi_data(SpiRxData, k[0], QspiBytes, 3));
      cmds.push_back(udma_env::qspi_eot());
      env.qspi_run(i, cmds, none, 3, 1, 0);
    end
  endtask

  // The monitor checks that CS_WAIT is not too short. Here it must not be much too long either.
  task chip_select_wait(int i);
    int unsigned waits [5] = '{0, 1, 20, 100, 255};
    word_q_t     cmds;
    foreach (waits[k]) begin
      cmds.delete();
      cmds.push_back(random_cfg());
      cmds.push_back(udma_env::qspi_sot(device_cs(i), waits[k]));
      cmds.push_back(udma_env::qspi_send(16'h00A5, 8));
      cmds.push_back(udma_env::qspi_eot());
      env.qspi_run(i, cmds, none, 0, 1, 0);
      if (waits[k] >= 100) check_not_too_long(i, waits[k]);
    end
  endtask

  // The QSPI needs about six clocks to go from one command to the next. Only for waits of 100
  // clocks or more: the next command has then come from L2 in time.
  function void check_not_too_long(int i, int unsigned clocks);
    check_count++;
    if (env.spi_vif[i].last_wait > real'(clocks) + 8.0) begin
      tb_error($sformatf("QSPI%0d: a wait of %0d clocks took %0.1f", i, clocks,
                         env.spi_vif[i].last_wait));
    end
  endfunction

  // EOT with and without its event, and frames that go on after an EOT that keeps chip select
  task end_of_transfer(int i);
    word_q_t cmds;
    for (int unsigned mode = 0; mode < 4; mode++) begin
      for (int unsigned options = 0; options < 4; options++) begin
        logic [31:0] cfg;
        int          cs;
        bit          event_gen, later_list;
        event_gen  = options[0];
        later_list = options[1];  // the rest of the frame is in a second command list
        cfg        = udma_env::qspi_cfg($urandom_range(3, 0), mode);
        cs         = device_cs(i);
        cmds.delete();
        cmds.push_back(cfg);
        cmds.push_back(udma_env::qspi_sot(cs));
        cmds.push_back(udma_env::qspi_send(16'($urandom), 16));
        cmds.push_back(udma_env::qspi_eot(1'b1, event_gen));
        if (later_list) begin
          env.qspi_run(i, cmds, none, 0, 1, 0);
          cmds.delete();
        end
        cmds.push_back(udma_env::qspi_data(SpiRxData, 1'b0, QspiBytes, 2));
        cmds.push_back(udma_env::qspi_eot(1'b0, !event_gen));
        env.qspi_run(i, cmds, none, 2, 1, 0);
      end
    end
  endtask

  task waits(int i);
    int unsigned cycles [4] = '{0, 1, 100, 255};
    word_q_t     cmds;
    foreach (cycles[k]) begin
      cmds.delete();
      cmds.push_back(random_cfg());
      cmds.push_back(udma_env::qspi_sot(device_cs(i)));
      cmds.push_back(udma_env::qspi_send(16'h0055, 8));
      cmds.push_back(udma_env::qspi_wait_cycles(cycles[k]));
      cmds.push_back(udma_env::qspi_send(16'h003C, 8));
      cmds.push_back(udma_env::qspi_eot());
      env.qspi_run(i, cmds, none, 0, 1, 0);
      if (cycles[k] >= 100) check_not_too_long(i, cycles[k]);
    end
  endtask

  // Both ports wait for one of the four event lines. The other three must not end the wait.
  task wait_for_event(int unsigned line);
    logic [7:0]  ids [4];
    int unsigned activity [2];
    word_q_t     cmds;
    ids[0] = 8'($urandom);
    for (int unsigned k = 1; k < 4; k++) ids[k] = ids[k-1] + 8'($urandom_range(60, 1));
    env.write_reg(0, CtrlCfgEvt, {ids[3], ids[2], ids[1], ids[0]});
    for (int i = 0; i < 2; i++) begin
      cmds.delete();
      cmds.push_back(random_cfg());
      cmds.push_back(udma_env::qspi_sot(device_cs(i)));
      cmds.push_back(udma_env::qspi_send(16'h0033, 8));
      cmds.push_back(udma_env::qspi_wait_event(line));
      cmds.push_back(udma_env::qspi_send(16'h00CC, 8));
      cmds.push_back(udma_env::qspi_eot());
      env.qspi_start(i, cmds, none, 0, 1, 0);
    end
    #(60 * 6 * env.sb.periph_period);  // the longest SPI clock period here is 6 peripheral clocks
    for (int i = 0; i < 2; i++) activity[i] = env.spi_vif[i].activity;
    env.event_vif.send_id(ids[0] - 8'd1);  // matches none of them
    for (int unsigned k = 0; k < 4; k++) begin
      if (k != line) env.event_vif.send_id(ids[k]);
      #(60 * 6 * env.sb.periph_period);
    end
    for (int i = 0; i < 2; i++) begin
      check_eq($sformatf("QSPI%0d: pin activity during a wait for event %0d", i, line),
               env.spi_vif[i].activity, activity[i]);
    end
    env.event_vif.send_id(ids[line]);
    fork
      env.qspi_finish(0);
      env.qspi_finish(1);
    join
  endtask

  // ------------------------------------------------------------------------------------------
  // Repeat loops
  // ------------------------------------------------------------------------------------------
  task loops(int i);
    int unsigned repeats [4] = '{0, 1, 2, 5};
    word_q_t     cmds;
    for (int unsigned commands = 1; commands <= 6; commands++) begin
      foreach (repeats[k]) loop(i, random_cfg(), device_cs(i), commands, repeats[k]);
    end
    loop(i, random_cfg(), device_cs(i), 1, 300);

    // Two loops in one frame, with nothing between them
    cmds.push_back(random_cfg());
    cmds.push_back(udma_env::qspi_sot(device_cs(i)));
    for (int unsigned n = 0; n < 2; n++) begin
      cmds.push_back(udma_env::qspi_rpt(3));
      cmds.push_back(udma_env::qspi_send({8'h0, 8'h10 + 8'(n)}, 8));
      cmds.push_back(udma_env::qspi_send({8'h0, 8'h20 + 8'(n)}, 8));
      cmds.push_back(udma_env::qspi_rpt_end());
    end
    cmds.push_back(udma_env::qspi_eot());
    env.qspi_run(i, cmds, none, 0, 1, 0);
    env.qspi_check_status(i);
  endtask

  // A loop with this many commands, and a frame after it. With four commands or more, each pass is
  // a frame of its own; with fewer, the loop is inside a frame.
  task loop(int i, logic [31:0] cfg, int cs, int unsigned commands, int unsigned repeats,
            int unsigned cmd_misalign = 0);
    word_q_t     cmds;
    int unsigned bytes;
    cmds.push_back(cfg);
    if (commands < 4) cmds.push_back(udma_env::qspi_sot(cs));
    cmds.push_back(udma_env::qspi_rpt(repeats));
    if (commands >= 4) cmds.push_back(udma_env::qspi_sot(cs));
    cmds.push_back(udma_env::qspi_send(16'h9A71, 16));
    if (commands >= 5) cmds.push_back(udma_env::qspi_dummy(4));
    if (commands == 2 || commands >= 4) begin
      cmds.push_back(udma_env::qspi_data(SpiRxData, 1'b1, QspiBytes, 2));
    end
    if (commands == 3) begin
      cmds.push_back(udma_env::qspi_data(SpiTxData, 1'b0, QspiBytes, 2));
      cmds.push_back(udma_env::qspi_data(SpiRxData, 1'b0, QspiBytes, 2));
    end
    if (commands == 6) cmds.push_back(udma_env::qspi_data(SpiTxData, 1'b1, QspiBytes, 2));
    if (commands >= 4) cmds.push_back(udma_env::qspi_eot());
    cmds.push_back(udma_env::qspi_rpt_end());
    if (commands >= 4) cmds.push_back(udma_env::qspi_sot(cs));
    cmds.push_back(udma_env::qspi_send(16'h005B, 8));
    cmds.push_back(udma_env::qspi_eot());
    bytes = 2 * repeats;
    env.qspi_run(i, cmds, (commands inside {3, 6}) ? udma_env::random_bytes(bytes) : none,
                 (commands == 1) ? 0 : bytes, 1, $urandom_range(3, 0), cmd_misalign);
    env.qspi_check_status(i);
  endtask

  // RX_CHECK with each comparison, word size, bit order and number of lanes: once with data that
  // it finds in the fourth pass or before, and once with data that it does not find.
  task checks(int i);
    for (int unsigned check_type = 0; check_type < 4; check_type++) begin
      for (int unsigned options = 0; options < 16; options++) begin
        int unsigned bits;
        logic [15:0] comp_data;
        bits = options[2] ? 16 : 8;
        if (options[3]) begin
          // The device sends spi_response(n) as byte n.
          comp_data = options[2] ? {spi_response(6), spi_response(7)} : {8'h0, spi_response(3)};
        end else begin
          // Not found: no word that the device sends here is all ones or all zeros.
          comp_data = (check_type inside {0, 1}) ? 16'hFFFF >> (16 - bits) : 16'h0;
        end
        check_loop(i, options[0], options[1], check_type, bits, comp_data);
      end
    end
  endtask

  task check_loop(int i, bit quad, bit lsb_first, int unsigned check_type, int unsigned bits,
                  logic [15:0] comp_data);
    word_q_t cmds;
    cmds.push_back(random_cfg());
    cmds.push_back(udma_env::qspi_sot(device_cs(i)));
    cmds.push_back(udma_env::qspi_rpt(5));
    cmds.push_back(udma_env::qspi_rx_check(quad, lsb_first, check_type, bits, comp_data));
    cmds.push_back(udma_env::qspi_send(16'h00E1, 8));  // left out after a match
    cmds.push_back(udma_env::qspi_rpt_end());
    cmds.push_back(udma_env::qspi_send(16'h007E, 8));
    cmds.push_back(udma_env::qspi_eot());
    env.qspi_run(i, cmds, none, 0, 1, 0);
    env.qspi_check_status(i);
  endtask

  // Read a flash status register until its busy bit is 0, as software does after a write. Each
  // pass is a frame of its own. The last one has no EOT, because a match leaves the loop at once,
  // so another EOT must follow the loop.
  task poll(int i);
    int unsigned busy_reads [3] = '{0, 1, 7};
    word_q_t     cmds;
    foreach (busy_reads[k]) begin
      for (int unsigned flash = 0; flash < 2; flash++) begin
        int cs;
        // The scoreboard cannot predict how often a real flash says that it is busy.
        if (flash == 1 && busy_reads[k] != 0) continue;
        cs = flash[0] ? i : device_cs(i);
        env.sb.spi_busy_reads[i] = busy_reads[k];
        cmds.delete();
        cmds.push_back(udma_env::qspi_cfg(2, 0));
        cmds.push_back(udma_env::qspi_rpt(100));
        cmds.push_back(udma_env::qspi_sot(cs, 1));
        cmds.push_back(udma_env::qspi_send(16'(FlashReadStatus1), 8));
        cmds.push_back(udma_env::qspi_rx_check(1'b0, 1'b0, 3, 8, 16'h0001));
        cmds.push_back(udma_env::qspi_eot(1'b0, 1'b0));
        cmds.push_back(udma_env::qspi_rpt_end());
        cmds.push_back(udma_env::qspi_eot());
        env.qspi_run(i, cmds, none, 0, 1, 0);
        env.qspi_check_status(i);
      end
    end
  endtask

  // ------------------------------------------------------------------------------------------
  // SETUP_UCA and SETUP_UCS: the command list starts the data channels itself
  // ------------------------------------------------------------------------------------------
  task channel_setup(int i);
    for (int unsigned beat = 1; beat <= 4; beat *= 2) begin
      word_q_t  cmds;
      l2_addr_t tx_addr, rx_addr;
      tx_addr = env.store(udma_env::random_bytes(8), $urandom_range(3, 0));
      rx_addr = env.alloc(8, $urandom_range(3, 0));
      cmds.push_back(udma_env::qspi_setup_uca(1'b1, tx_addr));
      cmds.push_back(udma_env::qspi_setup_ucs(1'b1, beat, 8));
      cmds.push_back(udma_env::qspi_setup_uca(1'b0, rx_addr));
      cmds.push_back(udma_env::qspi_setup_ucs(1'b0, beat, 8));
      cmds.push_back(random_cfg());
      cmds.push_back(udma_env::qspi_sot(device_cs(i)));
      cmds.push_back(udma_env::qspi_words(SpiTxData, 1'b0, 1'b0, 8, beat, 8));
      cmds.push_back(udma_env::qspi_words(SpiRxData, 1'b1, 1'b0, 8, beat, 8));
      cmds.push_back(udma_env::qspi_eot());
      env.qspi_run(i, cmds, none, 0, 1, 0);
    end
  endtask

  // Software writes a register of the TX channel, while commands set up the RX channel. Some of the
  // writes come in the same clock cycle as a command, and must not be lost.
  task register_writes(int i);
    word_q_t     cmds;
    int unsigned writes, lost;
    logic [1:0]  datasize;
    logic [31:0] value;
    repeat (300) cmds.push_back(udma_env::qspi_setup_uca(1'b0, l2_addr_t'($urandom)));
    env.qspi_start(i, cmds, none, 0, 1, 0);
    datasize = 2'd0;
    while (env.sb.qspi_cmd[i].busy()) begin
      datasize = (datasize == 2'd2) ? 2'd0 : datasize + 2'd1;
      env.write_reg(IdQspi + i + 1, TxCfg, 32'(datasize) << 1);
      env.read_reg(IdQspi + i + 1, TxCfg, value);
      writes++;
      if (value[2:1] != datasize) lost++;
    end
    env.qspi_finish(i);
    check_eq($sformatf("QSPI%0d: register writes lost during SETUP_UCA commands", i), lost, 0);
    check_count++;
    if (writes < 50) tb_error($sformatf("QSPI%0d: only %0d register writes made", i, writes));
  endtask
endclass
