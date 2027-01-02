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
// Environment: register access, buffer allocation and peripheral-level operations.
// Included by udma_tb_pkg.

typedef enum {
  QspiBytes,  // one byte per L2 access: any length
  QspiPacked  // four bytes per L2 access: the length must be a multiple of 4
} qspi_layout_e;

// The idle time before a character that the UART link partner sends, in sixteenths of a bit. Most
// characters follow the one before with no gap. The longest gap is ten bits.
class uart_gap;
  rand int unsigned sixteenths;
  constraint c_gap {sixteenths dist {0 := 70, [1:15] :/ 15, [16:160] :/ 15};}
endclass

class udma_env;
  // The top level sets every interface handle here; connect_scoreboard passes them on.
  virtual interface udma_tb_apb_if apb_vif;
  virtual interface udma_l2_if     l2_vif;
  virtual interface udma_event_if  event_vif;
  virtual interface udma_uart_if   uart_vif [2];
  virtual interface udma_flash_if  flash_vif [2];
  virtual interface udma_spi_if    spi_vif [2];
  virtual interface udma_i2c_if    i2c_vif [2];

  udma_scoreboard sb;
  udma_reg_model  model;

  // "std::" is needed because Verilator 5.054 does not find semaphore after a covergroup.
  local std::semaphore apb_lock;
  localparam l2_addr_t FirstBuffer = 'h1000;
  // The top 4 KB of L2 is kept for buffers that alloc_top places against the top.
  localparam int unsigned TopRegion = L2Bytes - 'h1000;
  local l2_addr_t      next_buffer = FirstBuffer;
  int unsigned         alloc_wraps = 0;
  l2_addr_t            alloc_high  = FirstBuffer;  // the highest next_buffer reached

  // When to give up on the test. A test can change these at the start of run().
  int unsigned max_errors = 5;   // 0 for no limit
  realtime     max_time   = 2s;  // simulated time since the start of the simulation

  string    test_name = "none";  // for the report
  local bit terminated = 1'b0;

  function new();
    sb       = new();
    model    = new();
    apb_lock = new(1);
  endfunction

  // Give the scoreboard the interface handles it monitors. Call before sb.run().
  function void connect_scoreboard();
    sb.apb_vif   = apb_vif;
    sb.l2_vif    = l2_vif;
    sb.event_vif = event_vif;
    sb.uart_vif  = uart_vif;
    sb.flash_vif = flash_vif;
    sb.spi_vif   = spi_vif;
    sb.i2c_vif   = i2c_vif;
  endfunction

  // ------------------------------------------------------------------------------------------
  // End of the simulation
  // ------------------------------------------------------------------------------------------
  // The only way to end the simulation: when the test has finished, after too many errors, or
  // after too much time. If two of these happen at once, the first one counts.
  task terminate(string reason);
    if (terminated) return;
    terminated = 1'b1;
    tb_info({"end of simulation: ", reason});
    report(test_name);
    $finish;
  endtask

  // End the simulation at the error limit or the time limit. Runs from the start of the
  // simulation until its end. +MAX_ERRORS=<n> replaces max_errors, whatever the test sets.
  task watch_limits();
    fork
      forever begin
        int unsigned limit;
        @(error_reported);
        if (!$value$plusargs("MAX_ERRORS=%d", limit)) limit = max_errors;
        if (limit != 0 && error_count >= limit) begin
          terminate($sformatf("the limit of %0d errors was reached", limit));
        end
      end
      begin
        // In short steps, so that a change to max_time takes effect
        while ($realtime < max_time) #(1ms);
        tb_error("simulation timeout");
        terminate("the time limit was reached");
      end
    join
  endtask

  // ------------------------------------------------------------------------------------------
  // Register access
  // ------------------------------------------------------------------------------------------
  task write_reg(int unsigned slot, logic [6:0] offset, logic [31:0] data);
    logic [31:0] unused_rdata;
    logic        timed_out;
    apb_lock.get(1);
    apb_vif.transfer({5'(slot), offset}, 1'b1, data, unused_rdata, timed_out);
    apb_lock.put(1);
    if (timed_out) tb_error($sformatf("APB write to slot %0d offset 0x%02h hung", slot, offset));
  endtask

  task read_reg(int unsigned slot, logic [6:0] offset, output logic [31:0] data);
    logic timed_out;
    apb_lock.get(1);
    apb_vif.transfer({5'(slot), offset}, 1'b0, 32'h0, data, timed_out);
    apb_lock.put(1);
    if (timed_out) tb_error($sformatf("APB read of slot %0d offset 0x%02h hung", slot, offset));
  endtask

  // Read that is allowed to hang.
  task probe_reg(int unsigned slot, logic [6:0] offset, output logic timed_out);
    logic [31:0] unused_rdata;
    apb_lock.get(1);
    apb_vif.transfer({5'(slot), offset}, 1'b0, 32'h0, unused_rdata, timed_out);
    apb_lock.put(1);
  endtask

  task wait_cycles(int unsigned n);
    repeat (n) @(posedge apb_vif.clk);
  endtask

  task enable_clocks();
    write_reg(0, CtrlCg, 32'h1FF);
    wait_cycles(10);
  endtask

  // ------------------------------------------------------------------------------------------
  // L2 buffers
  // ------------------------------------------------------------------------------------------
  // Buffers never overlap or share a word. misalign offsets the start within a word.
  // When a buffer would not fit below TopRegion, allocation starts again at FirstBuffer. Nothing
  // checks that the reused memory is free, so each restart is logged.
  function l2_addr_t alloc(int unsigned size, int unsigned misalign);
    l2_addr_t addr;
    if (32'(next_buffer) + misalign + ((size + 11) & ~3) >= TopRegion) begin
      alloc_wraps++;
      tb_info($sformatf("L2 allocator restarts at 0x%0h (restart %0d)", FirstBuffer,
                        alloc_wraps));
      next_buffer = FirstBuffer;
    end
    addr        = next_buffer + l2_addr_t'(misalign);
    next_buffer = {addr[L2ByteAddrWidth-1:2], 2'b00} + l2_addr_t'((size + 11) & ~3);
    if (next_buffer > alloc_high) alloc_high = next_buffer;
    return addr;
  endfunction

  // A buffer whose last byte is the last byte of L2. Only one may be in use at a time.
  function l2_addr_t alloc_top(int unsigned size);
    if (size == 0 || size > L2Bytes - TopRegion) tb_error($sformatf("alloc_top: size %0d", size));
    return l2_addr_t'(L2Bytes - size);
  endfunction

  function l2_addr_t store(byte_q_t data, int unsigned misalign, bit at_top = 1'b0);
    l2_addr_t addr;
    addr = at_top ? alloc_top(data.size()) : alloc(data.size(), misalign);
    foreach (data[i]) l2_vif.mem.data[addr + l2_addr_t'(i)] = data[i];
    return addr;
  endfunction

  static function byte_q_t random_bytes(int unsigned n);
    byte_q_t q;
    repeat (n) q.push_back(8'($urandom));
    return q;
  endfunction

  // ------------------------------------------------------------------------------------------
  // Channel control
  // ------------------------------------------------------------------------------------------
  task start_channel(int unsigned slot, logic [6:0] base, l2_addr_t addr, int unsigned size,
                     logic [31:0] cfg);
    write_reg(slot, base, L2Base | 32'(addr));
    write_reg(slot, base + 7'h4, size);
    write_reg(slot, base + 7'h8, cfg | CfgEn);
  endtask

  task wait_channel(udma_channel ch, int unsigned max_cycles);
    int unsigned n;
    n = 0;
    while (ch.busy() && n < max_cycles) begin
      @(posedge apb_vif.clk);
      n++;
    end
    if (ch.busy()) tb_error($sformatf("timeout waiting for %s", ch.name));
  endtask

  // Wait until every prediction has been met. The final checks report anything left over.
  task wait_idle(int unsigned max_cycles);
    int unsigned n;
    n = 0;
    while (!sb.is_idle(1'b0) && n < max_cycles) begin
      wait_cycles(50);
      n += 50;
    end
    wait_cycles(100);
  endtask

  // ------------------------------------------------------------------------------------------
  // UART
  // ------------------------------------------------------------------------------------------
  // The lowest baud rate: DIV is at its maximum, 65535.
  function real uart_min_baud();
    return (1s / sb.periph_period) / 65536.0;
  endfunction

  // The DUT samples the format when TX or RX goes from disabled to enabled. EN_TX and EN_RX pass
  // through synchronizers on the peripheral clock, so each change needs a few of its cycles.
  task uart_setup(int i, real baud, int unsigned data_bits, bit parity, bit two_stop,
                  logic [31:0] extra, bit en_tx = 1'b1, bit en_rx = 1'b1);
    uart_setup_t setup;
    setup           = '0;
    setup.div       = 16'(sb.uart_div(baud));
    setup.en_rx     = en_rx;
    setup.en_tx     = en_tx;
    setup.stop_bits = two_stop;
    setup.bits      = 2'(data_bits - 5);
    setup.parity_en = parity;
    write_reg(IdUart + i + 1, UartSetup, 32'h0);
    wait_cycles(20);
    #(10 * sb.periph_period);
    write_reg(IdUart + i + 1, UartSetup, setup | extra);
    wait_cycles(20);
    #(10 * sb.periph_period);
  endtask

  // at_top places the buffer against the top of L2: see alloc_top.
  task uart_tx(int i, byte_q_t data, int unsigned misalign, bit at_top = 1'b0);
    start_channel(IdUart + i + 1, TxSaddr, store(data, misalign, at_top), data.size(), 0);
  endtask

  // A character that the DUT drops with an overflow leaves the transfer short, so another one is
  // sent in its place. The scoreboard says how many are needed.
  task uart_rx(int i, byte_q_t data, int unsigned misalign, bit at_top = 1'b0,
               bit random_gaps = 1'b0);
    int unsigned missing;
    l2_addr_t    addr;
    uart_gap     gap;
    gap  = new();
    addr = at_top ? alloc_top(data.size()) : alloc(data.size(), misalign);
    start_channel(IdUart + i + 1, RxSaddr, addr, data.size(), 0);
    foreach (data[k]) begin
      if (random_gaps) begin
        if (gap.randomize() == 0) tb_error("UART gap: randomize() failed; is z3 installed?");
        sb.cov.cg_uart_gap.sample(gap.sixteenths);
        if (gap.sixteenths != 0) #(gap.sixteenths * uart_vif[i].bit_time / 16);
      end
      uart_send(i, data[k], 1'b0, 1'b1);
    end
    forever begin
      #(2 * uart_vif[i].bit_time);
      missing = sb.take_uart_rx_short(i);
      if (missing == 0) break;
      repeat (missing) uart_send(i, 8'($urandom), 1'b0, 1'b1);
    end
  endtask

  task uart_send(int i, logic [7:0] data, bit bad_parity, bit to_dma);
    sb.expect_uart_rx(i, data, bad_parity, to_dma);
    uart_vif[i].send(data, bad_parity);
  endtask

  // ------------------------------------------------------------------------------------------
  // QSPI
  // ------------------------------------------------------------------------------------------
  // The commands, with their fields named and ordered as in the User Manual
  // mode is the SPI mode, 0 to 3: its two bits are CPOL and CPHA.
  static function logic [31:0] qspi_cfg(int unsigned clkdiv, int unsigned mode);
    return {SpiCfg, 18'h0, 2'(mode), 8'(clkdiv)};
  endfunction

  static function logic [31:0] qspi_sot(int cs, int unsigned cs_wait = 0);
    return {SpiSot, 12'h0, 8'(cs_wait), 6'h0, 2'(cs)};
  endfunction

  static function logic [31:0] qspi_send(logic [15:0] data, int unsigned bits, bit quad = 1'b0);
    return {SpiSendCmd, quad, 6'h0, 5'(bits - 1), data};
  endfunction

  static function logic [31:0] qspi_dummy(int unsigned clocks);
    return {SpiDummy, 7'h0, 5'(clocks - 1), 16'h0};
  endfunction

  static function logic [31:0] qspi_wait_cycles(int unsigned cycles);
    return {SpiWait, 18'h0, 2'd1, 8'(cycles)};
  endfunction

  static function logic [31:0] qspi_wait_event(int unsigned line);
    return {SpiWait, 18'h0, 2'd0, 6'h0, 2'(line)};
  endfunction

  static function logic [31:0] qspi_data(logic [3:0] op, bit quad, qspi_layout_e layout,
                                         int unsigned bytes);
    return qspi_words(op, quad, 1'b0, 8, (layout == QspiPacked) ? 4 : 1, bytes);
  endfunction

  // TX_DATA, RX_DATA or FULL_DUPL with any kind of word
  //   per_beat  words in each L2 access: 1, 2 or 4
  static function logic [31:0] qspi_words(logic [3:0] op, bit quad, bit lsb_first,
                                          int unsigned bits, int unsigned per_beat,
                                          int unsigned words);
    return {op, quad, lsb_first, 3'b000, 2'($clog2(per_beat)), 5'(bits - 1), 16'(words - 1)};
  endfunction

  static function logic [31:0] qspi_rpt(int unsigned count);
    return {SpiRpt, 12'h0, 16'(count)};
  endfunction

  static function logic [31:0] qspi_rpt_end();
    return {SpiRptEnd, 28'h0};
  endfunction

  static function logic [31:0] qspi_rx_check(bit quad, bit lsb_first, int unsigned check_type,
                                             int unsigned bits, logic [15:0] comp_data);
    return {SpiRxCheck, quad, lsb_first, 2'(check_type), 4'h0, 4'(bits - 1), comp_data};
  endfunction

  static function logic [31:0] qspi_eot(bit keep_cs = 1'b0, bit event_gen = 1'b1);
    return {SpiEot, 26'h0, keep_cs, event_gen};
  endfunction

  static function logic [31:0] qspi_setup_uca(bit tx, l2_addr_t addr);
    return {SpiSetupUca, tx, 6'h0, 21'(L2Base | 32'(addr))};
  endfunction

  static function logic [31:0] qspi_setup_ucs(bit tx, int unsigned beat, int unsigned size);
    return {SpiSetupUcs, tx, 2'($clog2(beat)), 25'(size)};
  endfunction

  // Run one chip-select frame and wait until it has finished.
  // body holds the commands between SOT and EOT. cs is the chip select: the flash's by default.
  task qspi_frame(int i, logic [31:0] cfg, word_q_t body, byte_q_t tx, int unsigned rx_bytes,
                  qspi_layout_e layout, int unsigned misalign, int cs = -1);
    word_q_t cmds;
    cmds.push_back(cfg);
    cmds.push_back(qspi_sot(cs < 0 ? i : cs));
    foreach (body[k]) cmds.push_back(body[k]);
    cmds.push_back(qspi_eot());
    qspi_run(i, cmds, tx, rx_bytes, (layout == QspiPacked) ? 4 : 1, misalign);
  endtask

  // Have QSPI i carry out a list of commands, and wait until it has finished.
  //   tx        the bytes that the commands send from L2, if any
  //   rx_bytes  how many bytes they write to L2, 0 for none
  //   beat      bytes in each access to those buffers: 1, 2 or 4
  //   misalign  offset of those buffers from a word boundary, 0 to 3
  //   cmd_misalign  the same for the command list
  task qspi_run(int i, word_q_t cmds, byte_q_t tx, int unsigned rx_bytes, int unsigned beat,
                int unsigned misalign, int unsigned cmd_misalign = 0);
    qspi_start(i, cmds, tx, rx_bytes, beat, misalign, cmd_misalign);
    qspi_finish(i);
  endtask

  // The first half of qspi_run: does not wait.
  task qspi_start(int i, word_q_t cmds, byte_q_t tx, int unsigned rx_bytes, int unsigned beat,
                  int unsigned misalign, int unsigned cmd_misalign = 0);
    byte_q_t     cmd_bytes;
    logic [31:0] channel_cfg;
    int unsigned slot;
    slot        = IdQspi + i + 1;
    channel_cfg = $clog2(beat) << 1;
    foreach (cmds[k]) for (int b = 0; b < 4; b++) cmd_bytes.push_back(cmds[k][8*b +: 8]);
    if (rx_bytes != 0) begin
      start_channel(slot, RxSaddr, alloc(rx_bytes, misalign), rx_bytes, channel_cfg);
    end
    if (tx.size() != 0) begin
      start_channel(slot, TxSaddr, store(tx, misalign), tx.size(), channel_cfg);
    end
    start_channel(slot, CmdSaddr, store(cmd_bytes, cmd_misalign), cmd_bytes.size(), 0);
    @(posedge apb_vif.clk);  // the scoreboard has now seen it
  endtask

  // The second half. If the QSPI hangs, or does something unexpected on its pins, the error is
  // reported and the QSPI is reset, so that the next command list gets a fresh start.
  task qspi_finish(int i);
    // The QSPI has hung if its pins are silent for this long before the commands are finished. The
    // longest correct silence is 3.3 ms: a wait of 255 cycles, with CLKDIV = 255.
    localparam realtime QspiHangTime = 5ms;
    int unsigned eot, activity;
    realtime     last_activity;
    eot           = event_line(IdQspi + i, EvQspiEndOfTransfer);
    activity      = spi_vif[i].activity;
    last_activity = $realtime;
    while (!spi_vif[i].failed && $realtime - last_activity < QspiHangTime &&
           (spi_vif[i].plan.items.size() != 0 || sb.qspi_rx[i].busy() || sb.qspi_cmd[i].busy() ||
            sb.actual_events[eot] < sb.expected_events[eot])) begin
      @(posedge apb_vif.clk);
      if (spi_vif[i].activity != activity) begin
        activity      = spi_vif[i].activity;
        last_activity = $realtime;
      end
    end
    if (!spi_vif[i].failed && $realtime - last_activity >= QspiHangTime) begin
      spi_vif[i].fail("the QSPI has hung");
    end
    if (spi_vif[i].failed) begin
      qspi_recover(i);
    end else begin
      #(10 * sb.qspi_period(i));
      wait_cycles(20);
    end
  endtask

  // Check STATUS. Only valid when the QSPI has finished its commands.
  task qspi_check_status(int i);
    logic [31:0] status;
    read_reg(IdQspi + i + 1, QspiStatus, status);
    check_eq($sformatf("QSPI%0d STATUS", i), status, 32'(sb.qspi_status[i]));
    sb.cov.cg_spi_status.sample(sb.qspi_status[i]);
  endtask

  // Stop the channels and reset the QSPI. A SETUP_UCS command can start a channel again before the
  // reset, so the channels are cleared once more after it.
  task qspi_recover(int i);
    qspi_clear_channels(i);
    write_reg(0, CtrlRst, 32'h1 << (IdQspi + i));
    wait_cycles(100);
    write_reg(0, CtrlRst, 32'h0);
    wait_cycles(50);
    qspi_clear_channels(i);
    wait_cycles(50);
    spi_vif[i].restart();
    sb.recover_qspi(i);
  endtask

  task qspi_clear_channels(int i);
    localparam logic [31:0] CfgClr = 32'h40;
    write_reg(IdQspi + i + 1, CmdCfg, CfgClr);
    write_reg(IdQspi + i + 1, TxCfg, CfgClr);
    write_reg(IdQspi + i + 1, RxCfg, CfgClr);
  endtask

  // ------------------------------------------------------------------------------------------
  // I2C
  // ------------------------------------------------------------------------------------------
  // Have I2C controller i carry out a list of commands, and wait until it has finished.
  //   cmds      the command bytes, such as START, WR and STOP, which are placed in L2
  //   rx_bytes  how many bytes the commands read from the bus, 0 for none
  //   misalign  offset of the L2 buffers from a word boundary, 0 to 3
  // If the controller hangs, this reports an error and resets the controller.
  task i2c_run(int i, byte_q_t cmds, int unsigned rx_bytes, int unsigned misalign);
    bit unused_ok;
    i2c_try(i, cmds, rx_bytes, misalign, unused_ok);
  endtask

  // The same as i2c_run, for a caller that needs to know whether it worked: ok is 0 if the
  // controller hung or did something unexpected on the bus. The error is already reported.
  task i2c_try(int i, byte_q_t cmds, int unsigned rx_bytes, int unsigned misalign, output bit ok);
    i2c_start(i, cmds, rx_bytes, misalign);
    i2c_finish(i, ok);
  endtask

  // The first half of i2c_try: does not wait.
  task i2c_start(int i, byte_q_t cmds, int unsigned rx_bytes, int unsigned misalign);
    int unsigned slot;
    slot = IdI2c + i + 1;
    if (sb.i2c_failed[i]) i2c_recover(i);
    if (rx_bytes != 0) begin
      start_channel(slot, RxSaddr, alloc(rx_bytes, misalign), rx_bytes, 0);
    end
    start_channel(slot, TxSaddr, store(cmds, misalign), cmds.size(), 0);
    @(posedge apb_vif.clk);  // the scoreboard has now seen it
  endtask

  // The second half. After a failure, it resets the controller.
  task i2c_finish(int i, output bit ok);
    // The controller has hung if the bus is silent for this long before the commands are finished.
    // The longest correct silence is 2.6 ms: I2C_CMD_WAIT with its maximum count, at 100 kHz.
    localparam realtime I2cHangTime = 5ms;
    int unsigned left;
    realtime     last_item;
    ok        = 1'b1;
    last_item = $realtime;
    left      = sb.i2c_expected[i].size();
    while (sb.i2c_expected[i].size() != 0 && !sb.i2c_failed[i] &&
           $realtime - last_item < I2cHangTime) begin
      @(posedge apb_vif.clk);
      if (sb.i2c_expected[i].size() != left) begin
        left      = sb.i2c_expected[i].size();
        last_item = $realtime;
      end
    end
    if (sb.i2c_expected[i].size() != 0 && !sb.i2c_failed[i]) begin
      tb_error($sformatf("I2C%0d: the controller has hung", i));
      sb.i2c_failed[i] = 1'b1;
    end
    if (sb.i2c_failed[i]) begin
      i2c_recover(i);
      ok = 1'b0;
      return;
    end
    wait_channel(sb.i2c_rx[i], 20000);
    wait_cycles(200);
  endtask

  // The divider for an SCL rate of at most hz. Each bit has four phases of divider + 1 peripheral
  // clock cycles.
  function int unsigned i2c_divider(real hz);
    return int'($ceil((1s / sb.periph_period) / (4.0 * hz))) - 1;
  endfunction

  // The target stretches the clock after percent of the falling edges, for up to max_time.
  function void i2c_stretch(int i, int unsigned percent, realtime max_time);
    i2c_vif[i].stretch_max     = int'(max_time / sb.sys_period);
    i2c_vif[i].stretch_percent = percent;
  endfunction

  // Abort any transfer with a soft reset. The reset is held until the TX channel has delivered the
  // rest of the command list, which the controller discards.
  task i2c_soft_reset(int i);
    write_reg(IdI2c + i + 1, I2cSetup, 32'h1);
    wait_channel(sb.i2c_tx[i], 20000);
    #(50 * sb.periph_period);
    write_reg(IdI2c + i + 1, I2cSetup, 32'h0);
    #(10 * sb.periph_period);
  endtask

  // After a failure, give the next command list a fresh start. The soft reset uses up the commands
  // that are left, and the peripheral reset empties the FIFOs. The model restarts as well, or it
  // could hold SDA low.
  task i2c_recover(int i);
    i2c_soft_reset(i);
    write_reg(IdI2c + i + 1, RxCfg, 32'h60);  // clear the RX channel: see I2C_CLR_BIT
    i2c_vif[i].restart();
    write_reg(0, CtrlRst, 32'h1 << (IdI2c + i));
    wait_cycles(50);
    write_reg(0, CtrlRst, 32'h0);
    wait_cycles(50);
    sb.recover_i2c(i);
  endtask

  static function byte_q_t i2c_config(int unsigned div);
    byte_q_t q;
    q.push_back(8'hE0);
    q.push_back(8'(div >> 8));
    q.push_back(8'(div));
    return q;
  endfunction

  // START and the address of a write, for a device with a 7-bit or a 10-bit address
  static function byte_q_t i2c_address_cmds(logic [9:0] dev, bit ten_bit);
    byte_q_t q;
    q.push_back(8'h00);
    q.push_back(8'h80);
    if (ten_bit) begin
      q.push_back({5'b11110, dev[9:8], 1'b0});
      q.push_back(8'h80);
      q.push_back(dev[7:0]);
    end else begin
      q.push_back({dev[6:0], 1'b0});
    end
    return q;
  endfunction

  // START, address, pointer, data, STOP
  static function byte_q_t i2c_write_cmds(int unsigned div, logic [9:0] dev, logic [7:0] ptr,
                                          byte_q_t data, bit ten_bit = 1'b0);
    byte_q_t q, address;
    q       = i2c_config(div);
    address = i2c_address_cmds(dev, ten_bit);
    foreach (address[k]) q.push_back(address[k]);
    q.push_back(8'hC0);  // repeat the write for the pointer and all data bytes
    q.push_back(8'(data.size() + 1));
    q.push_back(8'h80);
    q.push_back(ptr);
    foreach (data[k]) q.push_back(data[k]);
    q.push_back(8'h20);
    return q;
  endfunction

  // START, address, pointer, repeated START, address, n reads, STOP
  // A 10-bit address is sent in full only before the pointer.
  static function byte_q_t i2c_read_cmds(int unsigned div, logic [9:0] dev, logic [7:0] ptr,
                                         int unsigned n, bit ten_bit = 1'b0);
    byte_q_t q, address;
    q       = i2c_config(div);
    address = i2c_address_cmds(dev, ten_bit);
    foreach (address[k]) q.push_back(address[k]);
    q.push_back(8'h80);
    q.push_back(ptr);
    q.push_back(8'h00);
    q.push_back(8'h80);
    q.push_back(ten_bit ? {5'b11110, dev[9:8], 1'b1} : {dev[6:0], 1'b1});
    if (n > 1) begin
      q.push_back(8'hC0);
      q.push_back(8'(n - 1));
      q.push_back(8'h40);
    end
    q.push_back(8'h60);
    q.push_back(8'h20);
    return q;
  endfunction

  // ------------------------------------------------------------------------------------------
  // Filter
  // ------------------------------------------------------------------------------------------
  // Put operands into L2, and run one operation on them
  task filter_run(filter_au_cfg_t au, logic [31:0] reg0, logic [31:0] reg1, word_q_t a,
                  int unsigned size_a, word_q_t b, int unsigned size_b, int unsigned size_out,
                  filter_threshold_t th = '0, filter_windows_t windows = '0);
    filter_start(au, reg0, reg1, a, size_a, b, size_b, size_out, th, windows);
    filter_wait();
  endtask

  // The same without waiting for the end. The Filter can hold one more operation while it runs one.
  // Each data size is 0, 1 or 2, for 1, 2 or 4 bytes. b is used only by the modes with a second
  // operand. Without windows, the Filter reads each operand once, and b must be as long as a.
  task filter_start(filter_au_cfg_t au, logic [31:0] reg0, logic [31:0] reg1, word_q_t a,
                    int unsigned size_a, word_q_t b, int unsigned size_b, int unsigned size_out,
                    filter_threshold_t th = '0, filter_windows_t windows = '0);
    int unsigned length, count, results;
    length  = (windows.count == 0) ? a.size() : 32'(windows.length);
    count   = (windows.count == 0) ? 1 : 32'(windows.count);
    results = filter_accumulates(au.mode) ? count : count * length;
    filter_buffer(FilterTxCh0, store(pack(a, size_a), $urandom_range(3)), size_a, length,
                  windows.address_a, count);
    if (filter_uses_b(au.mode)) begin
      filter_buffer(FilterTxCh1, store(pack(b, size_b), $urandom_range(3)), size_b, length,
                    windows.address_b, count);
    end
    if (!th.count_only) begin
      filter_buffer(FilterRxCh, alloc(results << size_out, $urandom_range(3)), size_out, results);
    end
    write_reg(IdFilter + 1, FilterAuCfg, au);
    write_reg(IdFilter + 1, FilterAuReg0, reg0);
    write_reg(IdFilter + 1, FilterAuReg1, reg1);
    if (th.used) begin
      write_reg(IdFilter + 1, FilterBincuTh, th.threshold);
      write_reg(IdFilter + 1, FilterBincuCnt, {th.count_en, 11'h0, th.count_goal});
      write_reg(IdFilter + 1, FilterBincuSetup, 32'(th.datasize));
    end
    write_reg(IdFilter + 1, FilterFilt, filter_connection(au.mode, th));
    write_reg(IdFilter + 1, FilterCmd, 32'h1);
    wait_cycles(1);
  endtask

  // Wait for the event of every operation, and then for the last results to reach L2. If there are
  // none, return at the event, so that a test can check that the count is final by then.
  task filter_wait();
    int unsigned n;
    n = 0;
    while (sb.filter_operations() != 0 && n < 20000) begin
      wait_cycles(1);
      n++;
    end
    if (sb.filter_operations() != 0) tb_error("timeout waiting for the Filter's event");
    if (sb.filter_out.busy()) begin
      wait_channel(sb.filter_out, 20000);
      wait_cycles(10);
    end
  endtask

  // Set up one channel of the Filter. base is the offset of its ADD register. Only an operand can
  // have windows.
  task filter_buffer(logic [6:0] base, l2_addr_t addr, int unsigned datasize, int unsigned length,
                     filter_address_e address = FilterLinear, int unsigned windows = 1);
    write_reg(IdFilter + 1, base, L2Base | 32'(addr));
    write_reg(IdFilter + 1, base + 7'h4, {22'h0, address, 6'h0, 2'(datasize)});
    write_reg(IdFilter + 1, base + 7'h8, length - 1);
    if (address != FilterLinear) write_reg(IdFilter + 1, base + 7'hC, windows - 1);
  endtask

  // The low 1 << datasize bytes of each word
  static function byte_q_t pack(word_q_t words, int unsigned datasize);
    byte_q_t q;
    foreach (words[i]) for (int k = 0; k < (1 << datasize); k++) q.push_back(words[i][8*k +: 8]);
    return q;
  endfunction
endclass
