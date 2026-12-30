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
// What the uDMA core does for every channel: continuous mode, CLR, sizes that are not a multiple of
// DATASIZE, and unaligned command lists. On both instances of the UART, the QSPI and the I2C.
// Included by udma_tests_pkg.

typedef struct {
  l2_addr_t    addr;
  int unsigned size;
} core_buffer_t;
typedef core_buffer_t core_buffer_q_t [$];

class core_test extends udma_test_base;
  localparam logic [31:0] CfgContinuous = 32'h1;
  localparam logic [31:0] CfgClr = 32'h40;
  localparam logic [9:0]  I2cTarget = 10'h050;

  local byte_q_t none;  // stays empty: no data to send from L2

  task run();
    env.enable_clocks();
    fork
      uart_port(0);
      uart_port(1);
      qspi_port(0);
      qspi_port(1);
      i2c_port(0);
      i2c_port(1);
    join
    env.wait_idle(20000);
  endtask

  task uart_port(int i);
    env.uart_setup(i, 115200.0, 8, 1'b0, 1'b0, 0);
    uart_continuous(i);
    uart_clear_tx(i);
    uart_clear_rx(i);
  endtask

  task qspi_port(int i);
    for (int unsigned beat = 1; beat <= 4; beat *= 2) begin
      qspi_rx(i, beat);
      qspi_tx(i, beat);
    end
    qspi_cmd(i);
    qspi_clear_rx(i);
    odd_sizes(i);
    unaligned_commands(i);
  endtask

  task i2c_port(int i);
    i2c_tx(i);
    i2c_rx(i);
  endtask

  // ------------------------------------------------------------------------------------------
  // Continuous mode
  // ------------------------------------------------------------------------------------------
  // Run one channel in continuous mode through these buffers, then stop it.
  //   base  the offset of the channel's SADDR register
  //   cfg   the CFG register, without EN and CONTINUOUS
  // The channel loads buffer k at its event k, counting from 1, and buffer 0 when it starts. So the
  // registers for buffer k are written after event k - 1. They are left alone if the buffer is the
  // same as the one before. The peripheral must be slow enough for this.
  task run_buffers(udma_channel ch, int unsigned slot, logic [6:0] base, logic [31:0] cfg,
                   core_buffer_q_t buffers);
    int unsigned first;
    bit          ok;
    first = env.sb.actual_events[ch.event_id];
    env.start_channel(slot, base, buffers[0].addr, buffers[0].size, cfg | CfgContinuous);
    for (int unsigned k = 1; k <= buffers.size(); k++) begin
      if (k == buffers.size()) begin
        env.write_reg(slot, base + 7'h8, cfg);  // stop after the buffer in progress
      end else if (buffers[k] != buffers[k-1]) begin
        env.write_reg(slot, base, L2Base | 32'(buffers[k].addr));
        env.write_reg(slot, base + 7'h4, buffers[k].size);
      end
      env.wait_cycles(2);
      if (env.sb.actual_events[ch.event_id] != first + k - 1) begin
        tb_error($sformatf("%s: the test wrote the registers of buffer %0d too late", ch.name, k));
      end
      wait_events(ch, first + k, ok);
      if (!ok) return;
    end
    env.wait_channel(ch, 20000);
  endtask

  // Wait until the channel has raised this many events since the start of the simulation.
  task wait_events(udma_channel ch, int unsigned count, output bit ok);
    // The slowest buffer is 20 UART characters at 115200 baud, which take 1.7 ms.
    localparam realtime Limit = 5ms;
    realtime began;
    began = $realtime;
    while (env.sb.actual_events[ch.event_id] < count && $realtime - began < Limit) begin
      @(posedge env.apb_vif.clk);
    end
    ok = env.sb.actual_events[ch.event_id] >= count;
    if (!ok) tb_error($sformatf("%s: no event at the end of a buffer", ch.name));
  endtask

  // Wait until the test above has started the channel.
  task wait_started(udma_channel ch);
    while (!ch.busy()) @(posedge env.apb_vif.clk);
  endtask

  // Four buffers: two different ones, the second one again, and a third one. Each size is a
  // multiple of step.
  function core_buffer_q_t rx_buffers(int unsigned min_size, int unsigned max_size,
                                      int unsigned step);
    core_buffer_q_t q;
    core_buffer_t   b;
    for (int unsigned k = 0; k < 4; k++) begin
      if (k != 2) begin
        b.size = step * $urandom_range(max_size / step, min_size / step);
        b.addr = env.alloc(b.size, $urandom_range(3, 0));
      end
      q.push_back(b);
    end
    return q;
  endfunction

  // The same, filled with random data
  function core_buffer_q_t tx_buffers(int unsigned min_size, int unsigned max_size,
                                      int unsigned step);
    core_buffer_q_t q;
    q = rx_buffers(min_size, max_size, step);
    foreach (q[k]) fill(q[k], udma_env::random_bytes(q[k].size));
    return q;
  endfunction

  function void fill(core_buffer_t b, byte_q_t data);
    foreach (data[k]) env.l2_vif.mem.data[b.addr + l2_addr_t'(k)] = data[k];
  endfunction

  function int unsigned total_size(core_buffer_q_t buffers);
    total_size = 0;
    foreach (buffers[k]) total_size += buffers[k].size;
  endfunction

  // ------------------------------------------------------------------------------------------
  // UART
  // ------------------------------------------------------------------------------------------
  task uart_continuous(int i);
    fork
      uart_tx(i);
      uart_rx(i);
    join
  endtask

  task uart_tx(int i);
    run_buffers(env.sb.uart_tx[i], IdUart + i + 1, TxSaddr, 0, tx_buffers(12, 20, 1));
  endtask

  task uart_rx(int i);
    core_buffer_q_t buffers;
    buffers = rx_buffers(1, 20, 1);
    fork
      run_buffers(env.sb.uart_rx[i], IdUart + i + 1, RxSaddr, 0, buffers);
      begin
        wait_started(env.sb.uart_rx[i]);
        uart_send(i, total_size(buffers));
      end
    join
  endtask

  // Send characters to the DUT, and one more for each that it drops with an overflow.
  task uart_send(int i, int unsigned count);
    while (count != 0) begin
      repeat (count) env.uart_send(i, 8'($urandom), 1'b0, 1'b1);
      #(2 * env.uart_vif[i].bit_time);
      count = env.sb.take_uart_rx_short(i);
    end
  endtask

  // CLR while the UART sends a character. It still sends what it has read from L2.
  task uart_clear_tx(int i);
    udma_channel    ch;
    core_buffer_q_t buffers;
    int unsigned    left;
    ch      = env.sb.uart_tx[i];
    buffers = tx_buffers(20, 20, 1);
    env.start_channel(IdUart + i + 1, TxSaddr, buffers[0].addr, buffers[0].size, CfgContinuous);
    env.wait_cycles(1);
    #($urandom_range(80, 40) * env.uart_vif[i].bit_time);
    left = ch.bytes_left();
    while (ch.bytes_left() == left) env.wait_cycles(1);
    clear(ch, IdUart + i + 1, TxSaddr);
    env.uart_tx(i, udma_env::random_bytes(3), 0);
    env.wait_channel(ch, 200000);
  endtask

  // CLR with the second buffer partly filled
  task uart_clear_rx(int i);
    core_buffer_q_t buffers;
    buffers = rx_buffers(10, 10, 1);
    env.start_channel(IdUart + i + 1, RxSaddr, buffers[0].addr, buffers[0].size, CfgContinuous);
    env.wait_cycles(1);
    uart_send(i, 10 + $urandom_range(9, 1));
    clear(env.sb.uart_rx[i], IdUart + i + 1, RxSaddr);
    env.uart_rx(i, udma_env::random_bytes(3), 0);
  endtask

  // Give CLR once the last L2 access is over, and check that the channel is off.
  task clear(udma_channel ch, int unsigned slot, logic [6:0] base);
    logic [31:0] got;
    env.wait_cycles(100);
    env.read_reg(slot, base + 7'h4, got);
    check_eq({ch.name, " bytes left before CLR"}, got, ch.bytes_left());
    env.write_reg(slot, base + 7'h8, CfgClr);
    env.wait_cycles(5);
    env.read_reg(slot, base + 7'h4, got);
    check_eq({ch.name, " bytes left after CLR"}, got, 32'h0);
    env.read_reg(slot, base + 7'h8, got);
    check_eq({ch.name, " EN after CLR"}, {31'h0, got[4]}, 32'h0);
  endtask

  // ------------------------------------------------------------------------------------------
  // QSPI
  // ------------------------------------------------------------------------------------------
  // The start of a frame for the SPI device: a flash would need its own opcodes and addresses.
  function word_q_t frame_start(int i);
    word_q_t cmds;
    cmds.push_back(udma_env::qspi_cfg($urandom_range(5, 2), $urandom_range(3, 0)));
    cmds.push_back(udma_env::qspi_sot((i + $urandom_range(3, 1)) % 4));
    cmds.push_back(udma_env::qspi_send(16'($urandom), 8));
    return cmds;
  endfunction

  // One RX_DATA command fills all the buffers. beat is the number of bytes in each L2 access.
  task qspi_rx(int i, int unsigned beat);
    core_buffer_q_t buffers;
    word_q_t        cmds;
    buffers = rx_buffers(64, 128, beat);
    cmds    = frame_start(i);
    cmds.push_back(udma_env::qspi_words(SpiRxData, 1'b0, 1'b0, 8, beat, total_size(buffers)));
    cmds.push_back(udma_env::qspi_eot());
    fork
      run_buffers(env.sb.qspi_rx[i], IdQspi + i + 1, RxSaddr, $clog2(beat) << 1, buffers);
      begin
        wait_started(env.sb.qspi_rx[i]);
        env.qspi_run(i, cmds, none, 0, 1, 0);
      end
    join
  endtask

  // One frame, with a TX_DATA command for each buffer. The scoreboard needs the data when it sees
  // the command, so each command goes to the QSPI after the channel has loaded that buffer.
  task qspi_tx(int i, int unsigned beat);
    udma_channel    ch;
    core_buffer_q_t buffers;
    int unsigned    first;
    ch      = env.sb.qspi_tx[i];
    buffers = tx_buffers(128, 160, beat);
    first   = env.sb.actual_events[ch.event_id];
    fork
      run_buffers(ch, IdQspi + i + 1, TxSaddr, $clog2(beat) << 1, buffers);
      begin
        wait_started(ch);
        foreach (buffers[k]) begin
          word_q_t cmds;
          bit      ok;
          cmds.delete();
          if (k == 0) cmds = frame_start(i);
          cmds.push_back(udma_env::qspi_words(SpiTxData, 1'b0, 1'b0, 8, beat, buffers[k].size));
          if (k == buffers.size() - 1) cmds.push_back(udma_env::qspi_eot());
          wait_events(ch, first + k, ok);
          if (!ok) break;
          env.wait_channel(env.sb.qspi_cmd[i], 20000);
          env.qspi_start(i, cmds, none, 0, 1, 0);
        end
      end
    join
    env.qspi_finish(i);
  endtask

  // Each buffer is a list of commands: a frame with 16 to 24 bytes.
  task qspi_cmd(int i);
    core_buffer_q_t buffers;
    for (int unsigned k = 0; k < 4; k++) begin
      core_buffer_t b;
      word_q_t      cmds;
      byte_q_t      bytes;
      if (k == 2) begin
        buffers.push_back(buffers[1]);
        continue;
      end
      bytes.delete();
      cmds = frame_start(i);
      repeat ($urandom_range(24, 16)) cmds.push_back(udma_env::qspi_send(16'($urandom), 8));
      cmds.push_back(udma_env::qspi_eot());
      foreach (cmds[n]) for (int s = 0; s < 4; s++) bytes.push_back(cmds[n][8*s +: 8]);
      b.size = bytes.size();
      b.addr = env.store(bytes, 0);
      buffers.push_back(b);
    end
    run_buffers(env.sb.qspi_cmd[i], IdQspi + i + 1, CmdSaddr, 0, buffers);
    env.qspi_finish(i);
  endtask

  // The device sends enough for one buffer and part of the next one. Then CLR.
  task qspi_clear_rx(int i);
    core_buffer_q_t buffers;
    word_q_t        cmds;
    int unsigned    bytes;
    buffers = rx_buffers(64, 64, 4);
    bytes   = 64 + 4 * $urandom_range(15, 1);
    cmds    = frame_start(i);
    cmds.push_back(udma_env::qspi_words(SpiRxData, 1'b0, 1'b0, 8, 4, bytes));
    cmds.push_back(udma_env::qspi_eot());
    env.start_channel(IdQspi + i + 1, RxSaddr, buffers[0].addr, 64, CfgContinuous | 32'h4);
    env.wait_cycles(1);
    env.qspi_start(i, cmds, none, 0, 1, 0);
    while (env.sb.qspi_rx[i].rx_expected.size() != 0 && !env.spi_vif[i].failed) begin
      env.wait_cycles(1);
    end
    clear(env.sb.qspi_rx[i], IdQspi + i + 1, RxSaddr);
    env.qspi_finish(i);
    cmds = frame_start(i);
    cmds.push_back(udma_env::qspi_words(SpiRxData, 1'b0, 1'b0, 8, 4, 16));
    cmds.push_back(udma_env::qspi_eot());
    env.qspi_run(i, cmds, none, 16, 4, 0);
  endtask

  // Every SIZE from one byte to three L2 accesses, at every alignment, with 2 and 4 bytes in each
  // access. The scoreboard checks that nothing outside the buffer is written.
  task odd_sizes(int i);
    for (int unsigned beat = 2; beat <= 4; beat *= 2) begin
      for (int unsigned misalign = 0; misalign < 4; misalign++) begin
        for (int unsigned size = 1; size <= 3 * beat; size++) begin
          odd_size(i, SpiRxData, beat, misalign, size);
          odd_size(i, SpiTxData, beat, misalign, size);
        end
      end
    end
  endtask

  // The QSPI must receive whole L2 accesses. The channel then writes only SIZE bytes to L2.
  task odd_size(int i, spi_cmd_e op, int unsigned beat, int unsigned misalign, int unsigned size);
    word_q_t     cmds;
    int unsigned words;
    words = (op == SpiRxData) ? (size + beat - 1) / beat * beat : size;
    cmds  = frame_start(i);
    cmds.push_back(udma_env::qspi_words(op, 1'b1, 1'b0, 8, beat, words));
    cmds.push_back(udma_env::qspi_eot());
    env.qspi_run(i, cmds, (op == SpiTxData) ? udma_env::random_bytes(size) : none,
                 (op == SpiRxData) ? size : 0, beat, misalign);
  endtask

  // The command channel always reads 4 bytes, so each command is split over two words.
  task unaligned_commands(int i);
    for (int unsigned misalign = 1; misalign < 4; misalign++) begin
      word_q_t cmds;
      cmds = frame_start(i);
      repeat ($urandom_range(20, 1)) cmds.push_back(udma_env::qspi_send(16'($urandom), 16));
      cmds.push_back(udma_env::qspi_eot());
      env.qspi_run(i, cmds, none, 0, 1, 0, misalign);
    end
  endtask

  // ------------------------------------------------------------------------------------------
  // I2C
  // ------------------------------------------------------------------------------------------
  // One write transfer, with its command list spread over the buffers. The second buffer holds only
  // data, so that it can be sent twice.
  task i2c_tx(int i);
    byte_q_t        data, repeated, cmds;
    core_buffer_q_t buffers;
    int unsigned    sizes [4];
    int unsigned    head, at;
    bit             unused_ok;
    sizes[0] = $urandom_range(24, 12);
    sizes[1] = $urandom_range(24, 12);
    sizes[2] = sizes[1];
    sizes[3] = $urandom_range(24, 12);
    repeated = udma_env::random_bytes(sizes[1]);
    data     = udma_env::random_bytes(sizes[0]);
    repeat (2) foreach (repeated[k]) data.push_back(repeated[k]);
    repeat (sizes[3]) data.push_back(8'($urandom));
    cmds = udma_env::i2c_write_cmds($urandom_range(40, 16), I2cTarget, 8'($urandom), data);
    head = cmds.size() - data.size() - 1;  // what comes before the data; the STOP comes after it
    sizes[0] += head;
    sizes[3] += 1;
    at = 0;
    foreach (sizes[k]) begin
      core_buffer_t b;
      byte_q_t      part;
      if (k == 2) begin
        b = buffers[1];
      end else begin
        part.delete();
        for (int unsigned n = 0; n < sizes[k]; n++) part.push_back(cmds[at + n]);
        b.size = sizes[k];
        b.addr = env.store(part, $urandom_range(3, 0));
      end
      buffers.push_back(b);
      at += sizes[k];
    end
    run_buffers(env.sb.i2c_tx[i], IdI2c + i + 1, TxSaddr, 0, buffers);
    env.i2c_finish(i, unused_ok);
  endtask

  // One read transfer that fills all the buffers
  task i2c_rx(int i);
    core_buffer_q_t buffers;
    buffers = rx_buffers(4, 24, 1);
    fork
      run_buffers(env.sb.i2c_rx[i], IdI2c + i + 1, RxSaddr, 0, buffers);
      begin
        wait_started(env.sb.i2c_rx[i]);
        env.i2c_run(i, udma_env::i2c_read_cmds($urandom_range(40, 16), I2cTarget, 8'($urandom),
                                               total_size(buffers)), 0, 0);
      end
    join
  endtask
endclass
