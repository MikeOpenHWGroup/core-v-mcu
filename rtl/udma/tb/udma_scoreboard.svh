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
// Scoreboard. Included by udma_tb_pkg.
//
// It watches the APB, L2, pin and event activity and predicts everything else from it, so the
// tests contain no checks on transferred data:
//   - Enabling a TX or command channel snapshots its L2 buffer. The bytes, or the bus activity
//     they encode, must then appear on the pins.
//     In continuous mode, the next buffer is taken from the channel's registers at each channel
//     event, as the User Manual describes.
//   - Data sent by a link partner, or predicted from the flash reference, must be written to the
//     L2 buffer of the matching RX channel.
//   - Starting the Filter predicts its results from the operands in L2 and from its registers.
//   - Every L2 access must match the next address of an active channel.
//   - Every event must be predicted, and every predicted event must occur.

// One DMA channel.
class udma_channel;
  string       name;
  int unsigned event_id;  // event line raised at the end of each transfer, or NumEvents if none
  bit          is_rx;
  bit          fixed_size;  // the beat size is fixed, not taken from the CFG register
  int unsigned beat_bytes;

  typedef struct {
    l2_addr_t addr;
    int unsigned size;
    int unsigned beat;
    int unsigned last;  // bytes in the last beat, which can be shorter than the others
  } transfer_t;

  transfer_t   pending [$];  // the first entry is in progress
  byte_q_t     rx_expected;  // RX: bytes that must be written to L2, in order
  bit          second_half = 1'b0;  // TX: an unaligned beat still needs its second word

  // The last start of this channel
  channel_e    kind;
  int          instance_no;
  int unsigned slot;
  logic [6:0]  base;                // the offset of its SADDR register
  l2_addr_t    start_addr;
  int unsigned start_size;
  bit          continuous = 1'b0;   // it runs in continuous mode

  function new(string name, int unsigned event_id, bit is_rx, bit fixed_size,
               int unsigned beat_bytes);
    this.name       = name;
    this.event_id   = event_id;
    this.is_rx      = is_rx;
    this.fixed_size = fixed_size;
    this.beat_bytes = beat_bytes;
  endfunction

  function void start(l2_addr_t addr, int unsigned size, int unsigned beat);
    transfer_t t;
    t.addr = addr;
    t.size = size;
    t.beat = beat;
    t.last = (size % beat == 0) ? beat : size % beat;
    pending.push_back(t);
    start_addr = addr;
    start_size = size;
  endfunction

  function int unsigned bytes_left();
    bytes_left = 0;
    foreach (pending[k]) bytes_left += pending[k].size;
  endfunction

  function void stop();
    pending.delete();
    second_half = 1'b0;
    continuous  = 1'b0;
  endfunction

  function bit busy();
    return pending.size() != 0;
  endfunction

  function void advance(int unsigned bytes);
    if (bytes >= pending[0].size) begin
      void'(pending.pop_front());
    end else begin
      pending[0].addr += l2_addr_t'(bytes);
      pending[0].size -= bytes;
    end
  endfunction

  // RX: the byte at the start of the pending transfer has been written to L2. Returns 1 if it was
  // the last one of a short, unaligned beat that would have needed a second word, at next_word,
  // had it been full.
  function bit written(output l2_addr_t next_word);
    int unsigned beat, last;
    int          offset;  // of the last beat, in its word
    beat      = pending[0].beat;
    last      = pending[0].last;
    offset    = int'(pending[0].addr[1:0]) - int'(last) + 1;
    next_word = {pending[0].addr[L2ByteAddrWidth-1:2], 2'b00} + l2_addr_t'(4);
    written   = 1'b0;
    if (pending[0].size == 1 && last != beat) begin
      // The peripheral's data still fills the whole beat. The rest of it goes nowhere.
      repeat (beat - last) if (rx_expected.size() != 0) void'(rx_expected.pop_front());
      written = offset >= 0 && offset + int'(beat) > 4;
    end
    advance(1);
  endfunction

  // TX: consume a word read at addr. Returns 0 if this channel did not need it.
  function bit match_read(l2_addr_t addr);
    l2_addr_t first;
    bit          crosses;
    if (!busy()) return 1'b0;
    first   = {pending[0].addr[L2ByteAddrWidth-1:2], 2'b00};
    crosses = (int'(pending[0].addr[1:0]) + pending[0].beat) > 4;
    if (!second_half) begin
      if (addr != first) return 1'b0;
      if (crosses) begin
        second_half = 1'b1;
        return 1'b1;
      end
    end else begin
      if (addr != first + l2_addr_t'(4)) return 1'b0;
      second_half = 1'b0;
    end
    advance(pending[0].beat);
    return 1'b1;
  endfunction
endclass

// The flash commands that the reference model knows
typedef enum logic [7:0] {
  FlashWriteStatus = 8'h01, FlashPageProgram = 8'h02, FlashRead = 8'h03,
  FlashWriteDisable = 8'h04, FlashReadStatus1 = 8'h05, FlashWriteEnable = 8'h06,
  FlashFastRead = 8'h0B, FlashSectorErase = 8'h20, FlashQuadPageProgram = 8'h32,
  FlashReadStatus2 = 8'h35, FlashQuadOutputRead = 8'h6B, FlashReadId = 8'h9F
} flash_cmd_e;

// Reference model of a serial flash, used to predict what each command returns.
class udma_flash_ref;
  logic [7:0] mem [int unsigned];
  bit         wel = 1'b0;
  bit         qe = 1'b0;

  function logic [7:0] read(int unsigned addr);
    int unsigned a;
    a = addr & 32'h00FF_FFFF;
    return mem.exists(a) ? mem[a] : 8'hFF;
  endfunction

  // Byte idx of the response to the command held in bytes_out.
  function logic [7:0] response(byte_q_t bytes_out, int unsigned idx);
    if (bytes_out.size() == 0) return 8'hFF;
    case (bytes_out[0])
      FlashReadStatus1: return {6'b0, wel, 1'b0};
      FlashReadStatus2: return {6'b0, qe, 1'b0};
      FlashReadId: begin
        case (idx % 3)
          0:       return 8'hC8;
          1:       return 8'h40;
          default: return 8'h18;
        endcase
      end
      FlashRead, FlashFastRead, FlashQuadOutputRead: return read(address(bytes_out) + idx);
      default: return 8'hFF;
    endcase
  endfunction

  function int unsigned address(byte_q_t b);
    if (b.size() < 4) return 0;
    return {8'h00, b[1], b[2], b[3]};
  endfunction

  // Apply a command's side effects when chip select rises.
  function void finish(byte_q_t b);
    int unsigned base;
    if (b.size() == 0) return;
    case (b[0])
      FlashWriteEnable: wel = 1'b1;
      FlashWriteDisable: wel = 1'b0;
      FlashWriteStatus: if (wel) begin
        qe  = (b.size() > 2) ? b[2][1] : 1'b0;
        wel = 1'b0;
      end
      FlashPageProgram, FlashQuadPageProgram: if (wel) begin
        base = address(b);
        for (int unsigned i = 4; i < b.size(); i++) begin
          int unsigned a;
          a = (base & 32'hFFFF_FF00) | ((base + i - 4) & 32'hFF);
          mem[a] = read(a) & b[i];
        end
        wel = 1'b0;
      end
      FlashSectorErase: if (wel) begin
        base = address(b) & 32'hFFFF_F000;
        for (int unsigned i = 0; i < 4096; i++) mem.delete(base + i);
        wel = 1'b0;
      end
      default: ;
    endcase
  endfunction
endclass

// Something that must happen on an I2C bus
typedef struct {
  bus_item_t   item;
  bit          busy_event;   // a START that makes the bus busy, which raises the status event
  bit          after_event;  // only after an event on wait_line, because of I2C_WAIT_EV
  int unsigned wait_line;
} i2c_expected_t;

class udma_scoreboard;
  virtual interface udma_tb_apb_if apb_vif;
  virtual interface udma_l2_if     l2_vif;
  virtual interface udma_event_if event_vif;
  virtual interface udma_uart_if  uart_vif [2];
  virtual interface udma_i2c_if   i2c_vif [2];
  virtual interface udma_flash_if flash_vif [2];
  virtual interface udma_spi_if   spi_vif [2];

  realtime sys_period = 0;     // both set by udma_tb_top
  realtime periph_period = 0;

  // When set, channel traffic is not predicted. Used by csr_test, which starts channels only to
  // read back their registers.
  bit csr_mode = 1'b0;

  bit trace = 1'b0;  // print register writes and L2 accesses

  udma_channel channels [$];
  udma_channel uart_rx [2], uart_tx [2], qspi_rx [2], qspi_tx [2], qspi_cmd [2];
  udma_channel i2c_rx [2], i2c_tx [2];
  udma_channel filter_a, filter_b, filter_out;
  int unsigned filter_ones = 0;  // what BINCU_VAL must be after the last use of the threshold unit

  int unsigned expected_events [NumEvents];
  int unsigned actual_events [NumEvents];
  logic [127:0] idle_events;  // resting level of the lines that the DUT does not drive

  logic [31:0] shadow [logic [11:0]];  // last value written to each register

  // Expected pin activity
  byte_q_t                uart_tx_expected [2];
  int unsigned            uart_overflows_seen [2];
  int unsigned            uart_rx_short [2];  // characters an RX transfer still needs after losses
  i2c_expected_t          i2c_expected [2][$];
  word_q_t                qspi_tx_words [2];  // TX beats waiting for a TX_DATA command
  udma_flash_ref          flash_ref [2];
  byte_q_t                qspi_frame [2];     // bytes sent since chip select fell
  // QSPI command decoder. A frame can span two command lists, so its state is kept.
  bit                     qspi_selected [2];
  bit                     qspi_to_flash [2];  // the frame is for the flash, not the SPI device
  logic [1:0]             qspi_cs [2];
  int unsigned            qspi_rx_idx [2];    // bytes received since chip select fell
  logic [31:0]            qspi_config [2];    // the last CFG command
  int unsigned            qspi_wait [2];      // SPI clocks to wait before the next pin activity
  bit                     qspi_in_loop [2];   // between RPT and RPT_END
  int unsigned            qspi_repeats [2];
  word_q_t                qspi_loop [2];      // the commands of the loop
  spi_status_e            qspi_status [2];    // STATUS once all commands so far have finished
  // In this many frames, the SPI device sends SpiBusy instead of its usual reply. A test sets it.
  int unsigned            spi_busy_reads [2];
  bit                     spi_busy [2];       // this is such a frame
  bit                     i2c_started [2];    // predicted bus state
  bit                     i2c_in_reset [2];   // SETUP.RESET is set
  // The bus did not do what was expected. The rest of its activity is ignored until
  // udma_env::i2c_recover, so that one failure gives one error.
  bit                     i2c_failed [2];
  int unsigned            i2c_stretches_seen [2];
  // Command decoder. A command can be split between two TX transfers, so its state is kept.
  i2c_cmd_e               i2c_op [2];         // the command that the next bytes belong to
  int unsigned            i2c_op_bytes [2];   // how many more bytes belong to it
  int unsigned            i2c_repeats [2];    // for the next read or write
  bit                     i2c_wait_ev [2];    // I2C_WAIT_EV comes before the next bus activity
  int unsigned            i2c_wait_line [2];
  bit                     i2c_event_came [2];  // the event that i2c_expected[i][0] waits for

  udma_coverage cov;

  int unsigned bytes_to_l2 = 0;
  int unsigned bytes_from_l2 = 0;

  function new();
    cov = new();
    for (int i = 0; i < 2; i++) begin
      int unsigned u, q, c;
      u = IdUart + i;
      q = IdQspi + i;
      c = IdI2c + i;
      uart_rx[i]  = new($sformatf("UART%0d RX", i), event_line(u, EvUartRxDone), 1'b1, 1'b1, 1);
      uart_tx[i]  = new($sformatf("UART%0d TX", i), event_line(u, EvUartTxDone), 1'b0, 1'b1, 1);
      qspi_rx[i]  = new($sformatf("QSPI%0d RX", i), event_line(q, EvQspiRxDone), 1'b1, 1'b0, 4);
      qspi_tx[i]  = new($sformatf("QSPI%0d TX", i), event_line(q, EvQspiTxDone), 1'b0, 1'b0, 4);
      qspi_cmd[i] = new($sformatf("QSPI%0d CMD", i), event_line(q, EvQspiCmdDone), 1'b0, 1'b1,
                        4);
      i2c_rx[i]   = new($sformatf("I2C%0d RX", i), event_line(c, EvI2cRxDone), 1'b1, 1'b1, 1);
      i2c_tx[i]   = new($sformatf("I2C%0d TX", i), event_line(c, EvI2cTxDone), 1'b0, 1'b1, 1);
      channels.push_back(uart_rx[i]);
      channels.push_back(uart_tx[i]);
      channels.push_back(qspi_rx[i]);
      channels.push_back(qspi_tx[i]);
      channels.push_back(qspi_cmd[i]);
      channels.push_back(i2c_rx[i]);
      channels.push_back(i2c_tx[i]);
      flash_ref[i] = new();
      reset_qspi(i);
      reset_i2c(i);
      i2c_in_reset[i] = 1'b0;
      i2c_failed[i]   = 1'b0;
      i2c_stretches_seen[i] = 0;
    end
    // The Filter has one event for the whole operation, and none for its TX channels.
    filter_a   = new("Filter operand A", NumEvents, 1'b0, 1'b0, 4);
    filter_b   = new("Filter operand B", NumEvents, 1'b0, 1'b0, 4);
    filter_out = new("Filter results", 4 * IdFilter, 1'b1, 1'b0, 4);
    channels.push_back(filter_a);
    channels.push_back(filter_b);
    channels.push_back(filter_out);
    foreach (expected_events[i]) begin
      expected_events[i] = 0;
      actual_events[i]   = 0;
    end
  endfunction

  function logic [31:0] get_shadow(int unsigned slot, logic [6:0] offset);
    logic [11:0] a;
    a = {5'(slot), offset};
    return shadow.exists(a) ? shadow[a] : 32'h0;
  endfunction

  // ------------------------------------------------------------------------------------------
  // Monitors
  // ------------------------------------------------------------------------------------------
  task run();
    idle_events = '0;
    idle_events[127:4*NumPeriphs] = event_vif.events[127:4*NumPeriphs];
    forever begin
      @(posedge apb_vif.clk);
      if (apb_vif.rst_n) begin
        if (apb_vif.psel && apb_vif.penable && apb_vif.pready) begin
          if (apb_vif.pslverr) tb_error("unexpected PSLVERR");
          if (apb_vif.pwrite) on_apb_write(apb_vif.paddr, apb_vif.pwdata);
          else on_apb_read(apb_vif.paddr, apb_vif.prdata);
        end
        check_uart_overflows();  // before check_events: the error event comes later
        check_events();
        if (event_vif.id_valid) on_event_id(event_vif.id);
        check_pins();
        check_l2();
      end
    end
  endtask

  // A UART that finds its RX FIFO full drops the character and flags an overflow. Losses are
  // legal, so they are expected here, as the DUT reports them. The flag comes during the stop bit
  // of the lost character, before the next one starts, so the lost one is the newest expected.
  function void check_uart_overflows();
    logic [31:0] irq_en;
    for (int i = 0; i < 2; i++) begin
      while (uart_overflows_seen[i] < uart_vif[i].overflows) begin
        uart_overflows_seen[i]++;
        cov.cg_uart_overflow.sample(uart_rx[i].busy());
        irq_en = get_shadow(IdUart + i + 1, UartIrqEn);
        if (irq_en[1]) expected_events[event_line(IdUart + i, EvUartError)]++;
        if (uart_rx[i].busy()) begin
          if (uart_rx[i].rx_expected.size() == 0) begin
            tb_error($sformatf("UART%0d RX: overflow, but no character was expected", i));
          end else begin
            void'(uart_rx[i].rx_expected.pop_back());
          end
          uart_rx_short[i]++;
        end
      end
    end
  endfunction

  // Characters that RX transfers on UART i are short of because of losses. The caller sends that
  // many more.
  function int unsigned take_uart_rx_short(int i);
    take_uart_rx_short = uart_rx_short[i];
    uart_rx_short[i]   = 0;
  endfunction

  function void check_events();
    logic [127:0] ev;
    ev = event_vif.events ^ idle_events;
    // csr_test starts the Filter only to read back its registers.
    if (csr_mode) ev[4*IdFilter +: 4] = '0;
    if (ev == '0) return;
    for (int unsigned i = 0; i < NumEvents; i++) begin
      if (ev[i]) begin
        actual_events[i]++;
        check_count++;
        sample_event(i);
        if (actual_events[i] > expected_events[i] && !qspi_failed_line(i)) begin
          tb_error({"unexpected ", event_name(i)});
        end
        foreach (channels[k]) begin
          if (channels[k].event_id == i && channels[k].continuous) next_buffer(channels[k]);
        end
      end
    end
  endfunction

  // A channel in continuous mode raised its event: it has loaded its next buffer from its
  // registers, or stopped if CONTINUOUS is now 0. A register write in the same clock cycle, or the
  // one before, may come too late for the DUT but not for this model, so tests must not write then.
  function void next_buffer(udma_channel ch);
    l2_addr_t    last_addr;
    int unsigned last_size;
    bit          same;
    if (!get_shadow(ch.slot, ch.base + 7'h8)[0]) begin
      ch.continuous = 1'b0;
      cov.cg_continuous.sample(ch.kind, ContStopped);
      return;
    end
    last_addr = ch.start_addr;
    last_size = ch.start_size;
    start_buffer(ch);
    same = (ch.start_addr == last_addr && ch.start_size == last_size);
    cov.cg_continuous.sample(ch.kind, same ? ContSameBuffer : ContNewBuffer);
  endfunction

  // CLR stops a channel at once. Data that it has already read from L2 is still sent. A test must
  // give it while the channel waits for its peripheral, not during an L2 access.
  function void clear_channel(udma_channel ch);
    if (ch.busy()) cov.cg_continuous.sample(ch.kind, ContCleared);
    if (ch.busy() && ch.kind == ChUartTx) begin
      repeat (ch.bytes_left()) void'(uart_tx_expected[ch.instance_no].pop_back());
    end
    ch.stop();
    expected_events[ch.event_id] = actual_events[ch.event_id];
  endfunction

  // Does this event line belong to a QSPI that has failed, and that env.qspi_recover has not reset
  // yet?
  function bit qspi_failed_line(int unsigned line);
    if (line < 4 * IdQspi || line >= 4 * IdI2c) return 1'b0;
    return spi_vif[instance_of(line)].failed;
  endfunction

  // Each peripheral has four event lines, and lines 4*k to 4*k+3 belong to peripheral k. The
  // peripherals come in pairs of the same kind (UART0, UART1, QSPI0, ...), so eight lines make up a
  // kind. event_e lists the four lines of each kind, kind by kind. Only UART, QSPI and I2C lines,
  // below 4 * IdSdio, have an event_e.
  function event_e event_of(int unsigned line);
    int unsigned kind, line_in_peripheral;
    kind = line / 8;
    line_in_peripheral = line % 4;
    return event_e'(4 * kind + line_in_peripheral);
  endfunction

  function int unsigned instance_of(int unsigned line);
    return line / 4 % 2;
  endfunction

  // For messages, such as "QSPI0 event EvQspiEndOfTransfer (line 11)"
  function string event_name(int unsigned line);
    string kinds [3] = '{"UART", "QSPI", "I2C"};
    if (line == 4 * IdFilter) return $sformatf("Filter end-of-transfer event (line %0d)", line);
    if (line == 4 * IdFilter + 1) return $sformatf("Filter ACT event (line %0d)", line);
    if (line >= 4 * IdSdio) return $sformatf("event on line %0d", line);
    return $sformatf("%s%0d event %s (line %0d)", kinds[line / 8], instance_of(line),
                     event_of(line).name(), line);
  endfunction

  function void sample_event(int unsigned line);
    if (csr_mode || line >= 4 * IdSdio) return;
    cov.cg_event.sample(event_of(line), int'(instance_of(line)));
  endfunction

  function void check_l2();
    if (csr_mode) return;
    if (l2_vif.ro_req && l2_vif.ro_gnt) on_l2_read(l2_vif.ro_addr[L2ByteAddrWidth-1:0]);
    if (l2_vif.wo_req && l2_vif.wo_gnt) begin
      on_l2_write(l2_vif.wo_addr[L2ByteAddrWidth-1:0], l2_vif.wo_wdata, l2_vif.wo_be);
    end
  endfunction

  function void on_l2_read(l2_addr_t addr);
    check_count++;
    if (trace) tb_info($sformatf("L2 read  0x%06h", addr));
    foreach (channels[i]) begin
      if (!channels[i].is_rx && channels[i].match_read(addr)) begin
        bytes_from_l2 += 4;
        return;
      end
    end
    tb_error($sformatf("L2 read at 0x%06h does not belong to an active TX channel", addr));
  endfunction

  // The next L2 write may have no byte enabled, if it is at this address.
  bit       empty_write_due = 1'b0;
  l2_addr_t empty_write_addr;

  function void on_l2_write(l2_addr_t addr, logic [31:0] data, logic [3:0] be);
    if (trace) tb_info($sformatf("L2 write 0x%06h = 0x%08h, be %04b", addr, data, be));
    // The uDMA core splits an unaligned beat over two words. If the last beat is short and fits in
    // the first word, the core still writes the second one, but with no byte enabled.
    if (be == 4'h0 && !(empty_write_due && addr == empty_write_addr)) begin
      tb_error($sformatf("L2 write at 0x%06h with no byte enabled", addr));
    end
    empty_write_due = 1'b0;
    for (int unsigned b = 0; b < 4; b++) begin
      if (be[b]) begin
        on_l2_write_byte(addr + l2_addr_t'(b), data[8*b +: 8] ^ {7'b0, l2_vif.fault_wdata});
      end
    end
  endfunction

  function void on_l2_write_byte(l2_addr_t addr, logic [7:0] data);
    logic [7:0] exp;
    foreach (channels[i]) begin
      if (channels[i].is_rx && channels[i].busy() && channels[i].pending[0].addr == addr) begin
        bytes_to_l2++;
        // The buffer of a read that a soft reset aborts may hold anything. So may that of a QSPI
        // that has failed.
        for (int k = 0; k < 2; k++) begin
          if ((channels[i] == i2c_rx[k] && i2c_in_reset[k]) ||
              (channels[i] == qspi_rx[k] && spi_vif[k].failed)) begin
            empty_write_due = channels[i].written(empty_write_addr);
            return;
          end
        end
        if (channels[i].rx_expected.size() == 0) begin
          tb_error($sformatf("%s wrote 0x%02h, but no data was expected", channels[i].name, data));
        end else begin
          exp = channels[i].rx_expected.pop_front();
          check_eq($sformatf("%s data at L2 0x%06h", channels[i].name, addr), {24'b0, data},
                   {24'b0, exp});
        end
        empty_write_due = channels[i].written(empty_write_addr);
        return;
      end
    end
    tb_error($sformatf("L2 write at 0x%06h does not belong to an active RX channel", addr));
  endfunction

  // The SoC's event controller sent an event ID. REG_CFG_EVT holds an ID for each of the four event
  // lines. An I2C_WAIT_EV ends only if its event comes after the bus activity before it.
  function void on_event_id(logic [7:0] id);
    logic [31:0] ids;
    ids = get_shadow(0, CtrlCfgEvt);
    for (int i = 0; i < 2; i++) begin
      if (i2c_expected[i].size() != 0 && i2c_expected[i][0].after_event &&
          ids[8*i2c_expected[i][0].wait_line +: 8] == id) begin
        i2c_event_came[i] = 1'b1;
      end
    end
  endfunction

  function void check_pins();
    for (int i = 0; i < 2; i++) begin
      while (uart_vif[i].received.size() != 0) begin
        logic [7:0] got, exp;
        got = uart_vif[i].received.pop_front();
        if (uart_tx_expected[i].size() == 0) begin
          tb_error($sformatf("UART%0d sent unexpected character 0x%02h", i, got));
        end else begin
          exp = uart_tx_expected[i].pop_front();
          check_eq($sformatf("UART%0d transmitted character", i), {24'b0, got}, {24'b0, exp});
        end
      end
      while (i2c_vif[i].observed.size() != 0) begin
        bus_item_t item;
        item = i2c_vif[i].observed.pop_front();
        if (!i2c_in_reset[i] && !i2c_failed[i]) on_i2c_item(i, item);
      end
      if (i2c_stretches_seen[i] != i2c_vif[i].stretches) begin
        i2c_stretches_seen[i] = i2c_vif[i].stretches;
        cov.cg_i2c_stretch.sample(i2c_vif[i].stretch_bit);
      end
    end
  endfunction

  function void on_i2c_item(int i, bus_item_t got);
    i2c_expected_t next;
    bus_item_t     exp;
    check_count++;
    if (i2c_expected[i].size() == 0) begin
      tb_error($sformatf("I2C%0d: unexpected %s on the bus", i, got.kind.name()));
      i2c_failed[i] = 1'b1;
      return;
    end
    next = i2c_expected[i].pop_front();
    exp  = next.item;
    if (next.after_event && !i2c_event_came[i]) begin
      tb_error($sformatf("I2C%0d: %s on the bus before event %0d, which I2C_WAIT_EV waits for", i,
                         got.kind.name(), next.wait_line));
      i2c_failed[i] = 1'b1;
      return;
    end
    i2c_event_came[i] = 1'b0;
    if (got.kind != exp.kind) begin
      tb_error($sformatf("I2C%0d: %s on the bus, expected %s", i, got.kind.name(),
                         exp.kind.name()));
      i2c_failed[i] = 1'b1;
      return;
    end
    if (got.kind == BusWrite) begin
      cov.cg_i2c_ack.sample(got.nack);
      check_eq($sformatf("I2C%0d written byte", i), {24'b0, got.data}, {24'b0, exp.data});
    end else if (got.kind == BusRead) begin
      check_eq($sformatf("I2C%0d read acknowledge", i), {31'b0, got.nack}, {31'b0, exp.nack});
      i2c_rx[i].rx_expected.push_back(got.data);
    end
  endfunction

  // ------------------------------------------------------------------------------------------
  // Prediction from register writes
  // ------------------------------------------------------------------------------------------
  function void on_apb_write(logic [11:0] addr, logic [31:0] data);
    int unsigned slot, id;
    logic [6:0]  offset;
    slot   = int'(addr[11:7]);
    offset = addr[6:0];
    // A UART_SETUP write that sets RX_CLEAN_FIFO changes none of the other fields.
    if (!(slot > IdUart && slot <= IdQspi && offset == UartSetup && data[5])) shadow[addr] = data;
    if (trace) tb_info($sformatf("APB write 0x%03h = 0x%08h", addr, data));
    if (slot == 0 || csr_mode) return;
    id = slot - 1;
    if (id < IdQspi) begin
      int i;
      i = int'(id - IdUart);
      if (offset == UartSetup && !data[5]) set_uart_format(i, data);
      if (offset == UartSetup && (data[5] || data[9:8] != 0)) cov.cg_uart_setup.sample(data);
      if (offset == UartSetup && !data[5] && data[9:8] != 0) begin
        cov.cg_uart_baud.sample(uart_baud(32'(data[31:16])), data[0], data[3]);
      end
      if (offset == RxCfg && data[4]) start_channel(uart_rx[i], ChUartRx, i, slot, RxSaddr);
      if (offset == TxCfg && data[4]) start_channel(uart_tx[i], ChUartTx, i, slot, TxSaddr);
      if (offset == RxCfg && data[6]) clear_channel(uart_rx[i]);
      if (offset == TxCfg && data[6]) clear_channel(uart_tx[i]);
    end else if (id < IdI2c) begin
      int i;
      i = int'(id - IdQspi);
      if (offset == RxCfg && data[4]) start_channel(qspi_rx[i], ChQspiRx, i, slot, RxSaddr);
      if (offset == TxCfg && data[4]) start_channel(qspi_tx[i], ChQspiTx, i, slot, TxSaddr);
      if (offset == CmdCfg && data[4]) start_channel(qspi_cmd[i], ChQspiCmd, i, slot, CmdSaddr);
      if (offset == RxCfg && data[6]) clear_channel(qspi_rx[i]);
      if (offset == TxCfg && data[6]) clear_channel(qspi_tx[i]);
      if (offset == CmdCfg && data[6]) clear_channel(qspi_cmd[i]);
    end else if (id < IdSdio) begin
      int i;
      i = int'(id - IdI2c);
      if (offset == I2cSetup) begin
        if (data[0]) begin
          cov.cg_i2c_reset.sample(i2c_expected[i].size() != 0);
          // The transfers that the reset prevents raise no status events.
          foreach (i2c_expected[i][k]) begin
            if (i2c_expected[i][k].busy_event) expected_events[event_line(id, EvI2cBusBusy)]--;
          end
          reset_i2c(i);
        end
        i2c_in_reset[i] = data[0];
        i2c_vif[i].dut_in_reset = data[0];
      end
      if (offset == RxCfg && data[4]) start_channel(i2c_rx[i], ChI2cRx, i, slot, RxSaddr);
      if (offset == TxCfg && data[4]) start_channel(i2c_tx[i], ChI2cTx, i, slot, TxSaddr);
    end else if (id == IdFilter) begin
      if (offset == FilterCmd && data[0]) predict_filter();
    end
  endfunction

  function void on_apb_read(logic [11:0] addr, logic [31:0] data);
    int unsigned slot;
    slot = int'(addr[11:7]);
    if (slot == 0 || csr_mode) return;
    if (slot <= IdQspi && addr[6:0] == UartError) cov.cg_uart_error.sample(data[1:0]);
    if (slot > IdI2c && slot <= IdSdio && addr[6:0] == I2cStatus) begin
      cov.cg_i2c_status.sample(data[1:0]);
    end
  endfunction

  // A write to the CFG register starts a channel. base is the channel's SADDR offset; SIZE and CFG
  // follow it.
  function void start_channel(udma_channel ch, channel_e kind, int i, int unsigned slot,
                              logic [6:0] base);
    ch.kind        = kind;
    ch.instance_no = i;
    ch.slot        = slot;
    ch.base        = base;
    ch.continuous  = get_shadow(slot, base + 7'h8)[0];
    start_buffer(ch);
  endfunction

  // The channel starts to transfer the buffer in its registers. Predict what that does.
  function void start_buffer(udma_channel ch);
    int unsigned slot;
    logic [6:0]  base;
    logic [31:0] cfg;
    logic [1:0]  datasize;
    l2_addr_t    addr;
    int unsigned beat, busy_channels;
    slot     = ch.slot;
    base     = ch.base;
    cfg      = get_shadow(slot, base + 7'h8);
    datasize = cfg[2:1];  // 0, 1 or 2 for 1, 2 or 4 bytes
    beat     = ch.fixed_size ? ch.beat_bytes : (1 << datasize);
    busy_channels = 0;
    foreach (channels[k]) if (channels[k] != ch && channels[k].busy()) busy_channels++;
    addr = l2_addr_t'(get_shadow(slot, base));
    cov.transfer(ch.kind, ch.instance_no, addr, get_shadow(slot, base + 7'h4), beat, cfg[0],
                 ch.busy(), busy_channels);
    ch.start(addr, get_shadow(slot, base + 7'h4), beat);
    expected_events[ch.event_id]++;
    case (ch.kind)
      ChUartTx:  predict_uart_tx(ch.instance_no, slot);
      ChQspiTx:  collect_qspi_tx(ch.instance_no, slot);
      ChQspiCmd: predict_qspi(ch.instance_no, slot);
      ChI2cTx:   predict_i2c(ch.instance_no, slot);
      default:   ;  // an RX channel: the peripheral's data is predicted when it is sent
    endcase
  endfunction

  // The Filter starts: predict its L2 accesses, its results and its events. The operands must
  // have equally many windows, of equal length, and the results must be in linear order.
  // The Filter can already be busy with one operation: the new one then waits for its event.
  function void predict_filter();
    filter_au_cfg_t au;
    logic [31:0]    reg0, reg1, a, b, result, sum;
    int unsigned    length, windows, results, size_a, size_b, size_out, last_ones;
    l2_addr_t       addr_a, addr_b, addr_out;
    bit             two, accumulates, queued;
    filter_threshold_t th;
    au       = get_shadow(IdFilter + 1, FilterAuCfg);
    reg0     = get_shadow(IdFilter + 1, FilterAuReg0);
    reg1     = get_shadow(IdFilter + 1, FilterAuReg1);
    two      = filter_uses_b(au.mode);
    accumulates = filter_accumulates(au.mode);
    length   = filter_length(FilterTxCh0);
    windows  = filter_windows(FilterTxCh0);
    results  = accumulates ? windows : windows * length;
    size_a   = filter_datasize(FilterTxCh0);
    size_b   = filter_datasize(FilterTxCh1);
    size_out = filter_datasize(FilterRxCh);
    addr_out = l2_addr_t'(get_shadow(IdFilter + 1, FilterRxCh));
    th       = filter_threshold();
    queued   = filter_operations() == 1;
    if (filter_operations() > 1 || au.bypass || filter_address(FilterTxCh0) == Filter2D ||
        (!th.count_only && (filter_address(FilterRxCh) != FilterLinear ||
                            filter_length(FilterRxCh) != results)) ||
        (two && (filter_address(FilterTxCh1) == Filter2D ||
                 filter_length(FilterTxCh1) != length ||
                 filter_windows(FilterTxCh1) != windows)) ||
        (th.used && th.count_en && th.count_goal == 0) ||
        get_shadow(IdFilter + 1, FilterFilt) != filter_connection(au.mode, th)) begin
      tb_error("Filter: the scoreboard cannot predict this operation");
      return;
    end
    last_ones = filter_ones;
    if (th.used) filter_ones = 0;
    for (int unsigned w = 0; w < windows; w++) begin
      addr_a = filter_window_addr(FilterTxCh0, w);
      addr_b = filter_window_addr(FilterTxCh1, w);
      sum    = '0;
      for (int unsigned i = 0; i < length; i++) begin
        a = filter_operand(read_beat(addr_a + l2_addr_t'(i << size_a), size_a), size_a,
                           au.use_signed);
        b = filter_operand(read_beat(addr_b + l2_addr_t'(i << size_b), size_b), size_b,
                           au.use_signed);
        result = filter_result(au.mode, a, b, reg0, reg1);
        sum   += result;
        if (accumulates) begin
          if (i != length - 1) continue;
          result = sum;
        end
        result = filter_shift(result, au);
        if (th.used) begin
          result = 32'(filter_above(result, th, au.use_signed));
          if (th.count_en) filter_ones += result;
        end
        for (int unsigned k = 0; !th.count_only && k < (1 << size_out); k++) begin
          filter_out.rx_expected.push_back(result[8*k +: 8]);
        end
      end
      filter_a.start(addr_a, length << size_a, 1 << size_a);
      if (two) filter_b.start(addr_b, length << size_b, 1 << size_b);
    end
    if (!th.count_only) filter_out.start(addr_out, results << size_out, 1 << size_out);
    expected_events[filter_out.event_id]++;
    if (th.used) begin
      if (th.count_en && filter_ones >= 32'(th.count_goal)) expected_events[4*IdFilter+1]++;
      cov.filter_threshold(th, two, au.use_signed, filter_ones, last_ones, queued);
    end
    addr_a = filter_window_addr(FilterTxCh0, 0);
    cov.filter(au, two, size_a, size_b, size_out, windows * length, addr_a[1:0], addr_out[1:0]);
    if (accumulates || filter_address(FilterTxCh0) != FilterLinear) begin
      cov.filter_windows(accumulates, two, filter_address(FilterTxCh0),
                         filter_address(FilterTxCh1), length, windows);
    end
  endfunction

  // Operations of the Filter that have been started, but have not raised their event yet
  function int unsigned filter_operations();
    return expected_events[filter_out.event_id] - actual_events[filter_out.event_id];
  endfunction

  // The settings of the threshold unit
  function filter_threshold_t filter_threshold();
    logic [31:0] connection, cnt;
    connection = get_shadow(IdFilter + 1, FilterFilt);
    cnt        = get_shadow(IdFilter + 1, FilterBincuCnt);
    filter_threshold.count_only = connection == FilterTwoBuffersCount ||
                                  connection == FilterOneBufferCount;
    filter_threshold.used       = filter_threshold.count_only ||
                                  connection == FilterTwoBuffersThreshold ||
                                  connection == FilterOneBufferThreshold;
    filter_threshold.threshold  = get_shadow(IdFilter + 1, FilterBincuTh);
    filter_threshold.datasize   = 2'(get_shadow(IdFilter + 1, FilterBincuSetup));
    filter_threshold.count_en   = cnt[31];
    filter_threshold.count_goal = cnt[19:0];
  endfunction

  // The settings of one channel of the Filter. base is the offset of its ADD register.
  // Elements in a window, or in the whole buffer if it is linear: LEN0 is that minus one.
  function int unsigned filter_length(logic [6:0] base);
    return get_shadow(IdFilter + 1, base + 7'h8) + 1;
  endfunction

  // LEN1 is the number of windows minus one.
  function int unsigned filter_windows(logic [6:0] base);
    if (filter_address(base) == FilterLinear) return 1;
    return get_shadow(IdFilter + 1, base + 7'hC) + 1;
  endfunction

  function filter_address_e filter_address(logic [6:0] base);
    logic [31:0] cfg;
    cfg = get_shadow(IdFilter + 1, base + 7'h4);
    return filter_address_e'(cfg[9:8]);
  endfunction

  // 0, 1 or 2 for elements of 1, 2 or 4 bytes
  function int unsigned filter_datasize(logic [6:0] base);
    return get_shadow(IdFilter + 1, base + 7'h4) & 32'h3;
  endfunction

  // Where a window starts
  function l2_addr_t filter_window_addr(logic [6:0] base, int unsigned window);
    l2_addr_t addr;
    addr = l2_addr_t'(get_shadow(IdFilter + 1, base));
    if (filter_address(base) != FilterSliding) return addr;
    return addr + l2_addr_t'(window << filter_datasize(base));
  endfunction

  // 1 << datasize bytes from L2
  function logic [31:0] read_beat(l2_addr_t addr, int unsigned datasize);
    read_beat = '0;
    for (int unsigned k = 0; k < (1 << datasize); k++) begin
      read_beat[8*k +: 8] = l2_vif.mem.data[addr + l2_addr_t'(k)];
    end
  endfunction

  function byte_q_t read_buffer(int unsigned slot, logic [6:0] base);
    byte_q_t     q;
    l2_addr_t addr;
    addr = l2_addr_t'(get_shadow(slot, base));
    for (int unsigned i = 0; i < get_shadow(slot, base + 7'h4); i++) begin
      q.push_back(l2_vif.mem.data[addr + l2_addr_t'(i)]);
    end
    return q;
  endfunction

  // UART_SETUP.DIV for a baud rate, by the formula in the User Manual
  function int unsigned uart_div(real baud);
    return unsigned'(int'((1s / periph_period) / baud)) - 1;  // int' rounds to nearest
  endfunction

  // The baud rate in UartBauds that DIV was calculated for, or 0 if there is none
  function int unsigned uart_baud(int unsigned div);
    foreach (UartBauds[k]) if (uart_div(UartBauds[k]) == div) return UartBauds[k];
    return 0;
  endfunction

  // The link partner runs at the exact baud rate, as a real one would. The DUT is slightly off,
  // because DIV is an integer.
  function void set_uart_format(int i, uart_setup_t setup);
    int unsigned baud;
    baud = uart_baud(32'(setup.div));
    uart_vif[i].bit_time   = (baud != 0) ? 1s / baud : periph_period * (setup.div + 1);
    uart_vif[i].parity_en  = setup.parity_en;
    uart_vif[i].data_bits  = 5 + 32'(setup.bits);
    uart_vif[i].two_stop   = setup.stop_bits;
    uart_vif[i].tx_enabled = setup.en_tx;
  endfunction

  // The bits of a byte that a UART character of the current format holds
  function logic [7:0] uart_char_mask(int i);
    return 8'hFF >> (8 - uart_vif[i].data_bits);
  endfunction

  function void predict_uart_tx(int i, int unsigned slot);
    byte_q_t q;
    q = read_buffer(slot, TxSaddr);
    foreach (q[k]) uart_tx_expected[i].push_back(q[k] & uart_char_mask(i));
  endfunction

  // Called just before a link partner sends a character to the DUT.
  function void expect_uart_rx(int i, logic [7:0] data, bit bad_parity, bit to_dma);
    logic [31:0] irq_en;
    uart_setup_t setup;
    bit          rx_irq_en, err_irq_en;
    irq_en     = get_shadow(IdUart + i + 1, UartIrqEn);
    setup      = get_shadow(IdUart + i + 1, UartSetup);
    rx_irq_en  = irq_en[0];
    err_irq_en = irq_en[1];
    cov.cg_uart_rx.sample(uart_delivery(bad_parity, to_dma, err_irq_en, setup.rx_polling_en),
                          uart_tx_expected[i].size() != 0);
    if (bad_parity) begin
      if (err_irq_en) expected_events[event_line(IdUart + i, EvUartError)]++;
    end else begin
      if (rx_irq_en && !setup.rx_polling_en) begin
        expected_events[event_line(IdUart + i, EvUartCharReceived)]++;
      end
      if (to_dma) uart_rx[i].rx_expected.push_back(data & uart_char_mask(i));
    end
  endfunction

  function uart_delivery_e uart_delivery(bit bad_parity, bit to_dma, bit err_irq_en,
                                         bit rx_polling_en);
    if (bad_parity) return err_irq_en ? RxParityInterrupt : RxParitySilent;
    if (to_dma) return RxToL2;
    return rx_polling_en ? RxPolled : RxInterrupt;
  endfunction

  function void expect_i2c(int i, bus_kind_e kind, logic [7:0] data, logic nack,
                           bit busy_event = 1'b0);
    i2c_expected_t next;
    next.item.kind   = kind;
    next.item.data   = data;
    next.item.nack   = nack;
    next.busy_event  = busy_event;
    next.after_event = i2c_wait_ev[i];
    next.wait_line   = i2c_wait_line[i];
    i2c_wait_ev[i]   = 1'b0;
    i2c_expected[i].push_back(next);
  endfunction

  // Decode an I2C command buffer into the expected bus activity.
  function void predict_i2c(int i, int unsigned slot);
    byte_q_t q;
    q = read_buffer(slot, TxSaddr);
    foreach (q[p]) begin
      if (i2c_op_bytes[i] == 0) predict_i2c_command(i, q[p]);
      else predict_i2c_operand(i, q[p]);
    end
  endfunction

  function void predict_i2c_command(int i, logic [7:0] command);
    i2c_cmd_e op;
    op        = i2c_cmd_e'(command[7:4]);
    i2c_op[i] = op;
    cov.i2c_command(i, op, i2c_repeats[i], i2c_started[i]);
    case (op)
      I2cStart: begin
        // The status event fires when the bus becomes busy, so not for a repeated START.
        expect_i2c(i, BusStart, 8'h00, 1'b0, !i2c_started[i]);
        if (!i2c_started[i]) expected_events[event_line(IdI2c + i, EvI2cBusBusy)]++;
        i2c_started[i] = 1'b1;
      end
      I2cStop: begin
        expect_i2c(i, BusStop, 8'h00, 1'b0);
        i2c_started[i] = 1'b0;
      end
      I2cRdAck, I2cRdNack: begin
        repeat (i2c_repeats[i]) expect_i2c(i, BusRead, 8'h00, op == I2cRdNack);
        i2c_repeats[i] = 1;
      end
      I2cWr: begin
        i2c_op_bytes[i] = i2c_repeats[i];
        i2c_repeats[i]  = 1;
      end
      I2cWait, I2cRpt: i2c_op_bytes[i] = 1;  // a count
      I2cCfg: i2c_op_bytes[i] = 2;           // the clock divider
      I2cWaitEv: begin
        i2c_wait_ev[i]   = 1'b1;
        i2c_wait_line[i] = 32'(command[1:0]);
        cov.cg_i2c_wait_ev.sample(command[1:0]);
      end
      default: tb_error($sformatf("I2C%0d: command 0x%0h is not modelled", i, op));
    endcase
  endfunction

  function void predict_i2c_operand(int i, logic [7:0] data);
    i2c_op_bytes[i]--;
    cov.i2c_operand(i, i2c_op[i], data);
    case (i2c_op[i])
      I2cWr: expect_i2c(i, BusWrite, data, 1'b0);
      I2cRpt: i2c_repeats[i] = 32'(data);
      default: ;
    endcase
  endfunction

  // A soft reset aborts the transfer, and the controller discards the commands that it still gets.
  function void reset_i2c(int i);
    i2c_expected[i].delete();
    i2c_started[i]    = 1'b0;
    i2c_op_bytes[i]   = 0;
    i2c_repeats[i]    = 1;
    i2c_wait_ev[i]    = 1'b0;
    i2c_event_came[i] = 1'b0;
  endfunction

  // Start again after a failure that has been reported.
  function void recover_i2c(int i);
    int unsigned first;
    reset_i2c(i);
    i2c_rx[i].rx_expected.delete();
    i2c_rx[i].stop();
    i2c_tx[i].continuous = 1'b0;
    first = event_line(IdI2c + i, EvI2cRxDone);
    for (int unsigned line = first; line < first + 4; line++) begin
      expected_events[line] = actual_events[line];
    end
    i2c_failed[i] = 1'b0;
  endfunction

  // The DUT will lose arbitration in the transfer that was just started, to a controller that
  // sends one write transfer with these bytes. Only that transfer is then seen on the bus.
  function void expect_i2c_arbitration_loss(int i, byte_q_t winner);
    reset_i2c(i);
    expect_i2c(i, BusStart, 8'h00, 1'b0);
    foreach (winner[k]) expect_i2c(i, BusWrite, winner[k], 1'b0);
    expect_i2c(i, BusStop, 8'h00, 1'b0);
    expected_events[event_line(IdI2c + i, EvI2cBusBusy)]++;
  endfunction

  // Queue the TX buffer as the 32-bit beats that the QSPI receives.
  function void collect_qspi_tx(int i, int unsigned slot);
    byte_q_t     q;
    logic [31:0] beat;
    int unsigned beat_bytes;
    q          = read_buffer(slot, TxSaddr);
    beat_bytes = qspi_tx[i].pending[$].beat;
    for (int unsigned p = 0; p < q.size(); p += beat_bytes) begin
      beat = '0;
      for (int unsigned b = 0; b < beat_bytes && p + b < q.size(); b++) beat[8*b +: 8] = q[p+b];
      qspi_tx_words[i].push_back(beat);
    end
  endfunction

  // ------------------------------------------------------------------------------------------
  // QSPI commands
  // ------------------------------------------------------------------------------------------
  // Decode a QSPI command buffer into the pin activity, the received data and the events.
  function void predict_qspi(int i, int unsigned slot);
    byte_q_t     q;
    logic [31:0] cmd;
    bit          unused_match;
    q = read_buffer(slot, CmdSaddr);
    for (int unsigned p = 0; p + 3 < q.size(); p += 4) begin
      cmd = {q[p+3], q[p+2], q[p+1], q[p]};
      cov.spi_command(i, cmd);
      if (spi_op(cmd) == SpiRpt) begin
        qspi_in_loop[i] = 1'b1;
        qspi_repeats[i] = spi_repeats(cmd);
        qspi_loop[i].delete();
      end else if (spi_op(cmd) == SpiRptEnd) begin
        qspi_in_loop[i] = 1'b0;
        predict_qspi_loop(i);
      end else if (qspi_in_loop[i]) begin
        if (spi_op(cmd) inside {SpiSetupUca, SpiSetupUcs}) begin
          tb_error($sformatf("QSPI%0d: a channel setup command in a loop is UNDEFINED", i));
        end
        qspi_loop[i].push_back(cmd);
      end else begin
        if (spi_op(cmd) == SpiRxCheck) begin
          tb_error($sformatf("QSPI%0d: SPI_CMD_RX_CHECK outside a loop is UNDEFINED", i));
        end
        predict_qspi_command(i, slot, cmd, unused_match);
      end
    end
    // If chip select is low already, the device may have to send its first bit now.
    if (spi_vif[i].selected && !spi_vif[i].frame.cpha && spi_vif[i].clock_no == 0) begin
      spi_vif[i].drive_next();
    end
  endfunction

  // Run the loop. A matching RX_CHECK ends it, without the commands after it.
  function void predict_qspi_loop(int i);
    bit matched;
    if (!(qspi_loop[i].size() inside {[1:6]})) begin
      tb_error($sformatf("QSPI%0d: a loop of %0d commands is UNDEFINED", i, qspi_loop[i].size()));
      return;
    end
    matched = 1'b0;
    for (int unsigned n = 0; n < qspi_repeats[i] && !matched; n++) begin
      foreach (qspi_loop[i][k]) if (!matched) begin
        predict_qspi_command(i, IdQspi + i + 1, qspi_loop[i][k], matched);
      end
    end
    qspi_status[i] = matched ? StatMatched : StatNotMatched;
    cov.cg_spi_loop.sample(qspi_loop[i].size(), matched);
  endfunction

  // matched is set by an RX_CHECK that finds what it looks for.
  function void predict_qspi_command(int i, int unsigned slot, logic [31:0] cmd,
                                     output bit matched);
    logic [31:0] received;
    spi_pin_t    pin;
    matched = 1'b0;
    if (spi_op(cmd) inside {SpiSendCmd, SpiDummy, SpiTxData, SpiRxData, SpiRxCheck, SpiFullDupl} &&
        !qspi_selected[i]) begin
      tb_error($sformatf("QSPI%0d: command 0x%08h without a chip select", i, cmd));
    end
    case (spi_op(cmd))
      SpiCfg: qspi_config[i] = cmd;
      SpiSot: predict_qspi_sot(i, cmd);
      SpiSendCmd: begin
        predict_spi_word(i, spi_short_word_bits(cmd), spi_qpi(cmd), 1'b0, 1'b1, 1'b0,
                         32'(spi_command_data(cmd)), 32'h0);
        push_frame(i, 32'(spi_command_data(cmd)), spi_short_word_bits(cmd));
      end
      SpiDummy: begin
        pin        = new_pin(PinDummy);
        pin.clocks = spi_word_bits(cmd);
        expect_spi(i, pin);
      end
      SpiWait: if (!spi_wait_is_event(cmd)) qspi_wait[i] += spi_wait_cycles(cmd);
      SpiTxData, SpiRxData, SpiFullDupl: predict_qspi_data(i, cmd);
      SpiRxCheck: begin
        received = next_reply(i, spi_short_word_bits(cmd));
        predict_spi_word(i, spi_short_word_bits(cmd), spi_qpi(cmd), spi_lsb(cmd), 1'b0, 1'b1,
                         32'h0, received);
        matched = spi_check_matches(cmd, received[15:0]);
        cov.cg_spi_check_result.sample(cmd[25:24], matched);
      end
      SpiEot: begin
        if (spi_event_gen(cmd)) expected_events[event_line(IdQspi + i, EvQspiEndOfTransfer)]++;
        if (!spi_keep_cs(cmd) && qspi_selected[i]) begin
          pin      = new_pin(PinDeselect);
          expect_spi(i, pin);
          if (qspi_to_flash[i]) flash_ref[i].finish(qspi_frame[i]);
          qspi_selected[i] = 1'b0;
        end
      end
      // These two do what writes to the channel's registers would do.
      SpiSetupUca: shadow[{5'(slot), spi_setup_tx(cmd) ? TxSaddr : RxSaddr}] = 32'(l2_addr_t'(cmd));
      SpiSetupUcs: begin
        logic [6:0] base;
        base = spi_setup_tx(cmd) ? TxSaddr : RxSaddr;
        shadow[{5'(slot), base + 7'h4}] = 32'(cmd[19:0]);
        shadow[{5'(slot), base + 7'h8}] = {29'h0, cmd[26:25], 1'b0};
        if (spi_setup_tx(cmd)) begin
          start_channel(qspi_tx[i], ChQspiTx, i, slot, base);
        end else begin
          start_channel(qspi_rx[i], ChQspiRx, i, slot, base);
        end
      end
      default: tb_error($sformatf("QSPI%0d: command 0x%0h is not modelled", i, cmd[31:28]));
    endcase
  endfunction

  function void predict_qspi_sot(int i, logic [31:0] cmd);
    spi_pin_t pin;
    if (qspi_selected[i]) begin
      // After an EOT that keeps chip select, SOT only waits.
      if (spi_cs(cmd) != qspi_cs[i]) begin
        tb_error($sformatf("QSPI%0d: two chip selects at once are not modelled", i));
      end
    end else begin
      pin        = new_pin(PinSelect);
      pin.cs     = spi_cs(cmd);
      pin.cpol   = qspi_config[i][9];
      pin.cpha   = qspi_config[i][8];
      pin.period = qspi_period(i);
      expect_spi(i, pin);
      qspi_frame[i].delete();
      qspi_selected[i] = 1'b1;
      qspi_cs[i]       = spi_cs(cmd);
      qspi_rx_idx[i]   = 0;
      qspi_to_flash[i] = (int'(spi_cs(cmd)) == i);
      spi_busy[i]      = (spi_busy_reads[i] != 0);
      if (spi_busy[i]) spi_busy_reads[i]--;
    end
    qspi_wait[i] = spi_cs_wait(cmd);
  endfunction

  // The period of the SPI clock, for the CLKDIV of the last CFG command
  function realtime qspi_period(int i);
    int unsigned clkdiv;
    clkdiv = 32'(qspi_config[i][7:0]);
    return periph_period * ((clkdiv == 0) ? 1 : 2 * clkdiv);
  endfunction

  // An item for the plan, with every other field 0
  function spi_pin_t new_pin(spi_pin_e kind);
    spi_pin_t pin;
    pin = '{kind: kind, default: '0};
    return pin;
  endfunction

  function void expect_spi(int i, spi_pin_t pin);
    pin.wait_clocks = qspi_wait[i];
    qspi_wait[i]    = 0;
    spi_vif[i].plan.items.push_back(pin);
  endfunction

  function void predict_spi_word(int i, int unsigned bits, bit quad, bit lsb_first,
                                 bit dut_sends, bit device_sends, logic [31:0] sent,
                                 logic [31:0] reply);
    spi_pin_t pin;
    if (qspi_to_flash[i] && lsb_first) begin
      tb_error($sformatf("QSPI%0d: the flash has no LSB first", i));
    end
    pin              = new_pin(PinWord);
    pin.bits         = bits;
    pin.clocks       = quad ? bits / 4 : bits;
    pin.quad         = quad;
    pin.lsb_first    = lsb_first;
    pin.dut_sends    = dut_sends;
    pin.device_sends = device_sends;
    pin.sent         = sent & (32'hFFFF_FFFF >> (32 - bits));
    pin.reply        = reply;
    expect_spi(i, pin);
  endfunction

  // The next word of the reply of the flash or the SPI device, most significant byte first
  function logic [31:0] next_reply(int i, int unsigned bits);
    logic [31:0] word;
    logic [7:0]  reply;
    word = '0;
    for (int unsigned b = 0; b < bits / 8; b++) begin
      if (qspi_to_flash[i]) reply = flash_ref[i].response(qspi_frame[i], qspi_rx_idx[i]);
      else reply = spi_busy[i] ? SpiBusy : spi_response(qspi_rx_idx[i]);
      word = {word[23:0], reply};
      qspi_rx_idx[i]++;
    end
    return word;
  endfunction

  // TX_DATA, RX_DATA and FULL_DUPL
  function void predict_qspi_data(int i, logic [31:0] cmd);
    int unsigned bits, wpb, beat_bytes;
    bit          sends, receives, quad;
    logic [31:0] tx_beat, rx_beat, sent, reply;
    bits       = spi_word_bits(cmd);
    wpb        = spi_words_per_beat(cmd);
    sends      = spi_op(cmd) != SpiRxData;
    receives   = spi_op(cmd) != SpiTxData;
    quad       = spi_qpi(cmd) && spi_op(cmd) != SpiFullDupl;
    beat_bytes = qspi_rx[i].busy() ? qspi_rx[i].pending[$].beat : 4;
    tx_beat    = '0;
    rx_beat    = '0;
    if (qspi_to_flash[i] && sends && receives) begin
      tb_error($sformatf("QSPI%0d: the flash has no full duplex", i));
    end
    for (int unsigned w = 0; w < spi_words(cmd); w++) begin
      if (sends && w % wpb == 0) begin  // the first word of a beat
        if (qspi_tx_words[i].size() == 0) begin
          tb_error($sformatf("QSPI%0d: TX_DATA needs more data than the TX channel holds", i));
          return;
        end
        tx_beat = qspi_tx_words[i].pop_front();
      end
      sent  = tx_beat >> slot_shift(w, wpb);
      reply = receives ? next_reply(i, bits) : 32'h0;
      predict_spi_word(i, bits, quad, spi_lsb(cmd), sends, receives, sent, reply);
      if (sends) push_frame(i, sent, bits);
      rx_beat |= reply << slot_shift(w, wpb);
      if (receives && w % wpb == wpb - 1) begin  // the last word of a beat
        for (int unsigned b = 0; b < beat_bytes; b++) begin
          qspi_rx[i].rx_expected.push_back(rx_beat[8*b +: 8]);
        end
        rx_beat = '0;
      end
    end
  endfunction

  function void reset_qspi(int i);
    qspi_selected[i] = 1'b0;
    qspi_config[i]   = '0;
    qspi_wait[i]     = 0;
    qspi_in_loop[i]  = 1'b0;
    qspi_status[i]   = StatNone;
    spi_busy_reads[i] = 0;
    qspi_tx_words[i].delete();
  endfunction

  // Start again after a failure that has been reported and a reset of the QSPI.
  function void recover_qspi(int i);
    int unsigned first;
    reset_qspi(i);
    qspi_rx[i].rx_expected.delete();
    qspi_rx[i].stop();
    qspi_tx[i].stop();
    qspi_cmd[i].stop();
    first = event_line(IdQspi + i, EvQspiRxDone);
    for (int unsigned line = first; line < first + 4; line++) begin
      expected_events[line] = actual_events[line];
    end
  endfunction

  // Append a word to the current frame, most significant byte first.
  function void push_frame(int i, logic [31:0] word, int unsigned bits);
    for (int b = int'(bits) - 8; b >= 0; b -= 8) qspi_frame[i].push_back(8'(word >> b));
  endfunction

  // A 32-bit beat holds wpb words, one in each slot of 32 / wpb bits, the first word in the
  // lowest slot.
  function int unsigned slot_shift(int unsigned w, int unsigned wpb);
    int unsigned slot_in_beat, slot_bits;
    slot_in_beat = w % wpb;
    slot_bits    = 32 / wpb;
    return slot_in_beat * slot_bits;
  endfunction

  // ------------------------------------------------------------------------------------------
  // End of test
  // ------------------------------------------------------------------------------------------
  // With verbose set, report everything still outstanding as errors.
  function bit is_idle(bit verbose);
    bit idle;
    idle = 1'b1;
    foreach (channels[i]) begin
      if (channels[i].busy()) begin
        idle = 1'b0;
        if (verbose) tb_error($sformatf("%s: transfer incomplete, %0d bytes left",
                                        channels[i].name, channels[i].pending[0].size));
      end
      if (channels[i].rx_expected.size() != 0) begin
        idle = 1'b0;
        if (verbose) tb_error($sformatf("%s: %0d received bytes never reached L2",
                                        channels[i].name, channels[i].rx_expected.size()));
      end
    end
    for (int i = 0; i < 2; i++) begin
      if (uart_tx_expected[i].size() != 0) begin
        idle = 1'b0;
        if (verbose) tb_error($sformatf("UART%0d: %0d characters never transmitted", i,
                                        uart_tx_expected[i].size()));
      end
      if (spi_vif[i].plan.items.size() != 0) begin
        idle = 1'b0;
        if (verbose) tb_error($sformatf("QSPI%0d: %0d words or chip select changes never seen", i,
                                        spi_vif[i].plan.items.size()));
      end
      if (i2c_expected[i].size() != 0) begin
        idle = 1'b0;
        if (verbose) tb_error($sformatf("I2C%0d: %0d bus items never seen", i,
                                        i2c_expected[i].size()));
      end
    end
    foreach (expected_events[i]) begin
      // The summary replaces numbers with N, so "fewer" or "more" is what tells failures apart.
      if (actual_events[i] < expected_events[i]) begin
        idle = 1'b0;
        if (verbose) tb_error($sformatf("%s: %0d fewer events than expected (%0d, not %0d)",
                                        event_name(i), expected_events[i] - actual_events[i],
                                        actual_events[i], expected_events[i]));
      end else if (actual_events[i] > expected_events[i]) begin
        idle = 1'b0;
        if (verbose) tb_error($sformatf("%s: %0d more events than expected (%0d, not %0d)",
                                        event_name(i), actual_events[i] - expected_events[i],
                                        actual_events[i], expected_events[i]));
      end
    end
    return idle;
  endfunction

  task final_checks();
    logic [7:0] data;
    void'(is_idle(1'b1));
    for (int i = 0; i < 2; i++) begin
      if (qspi_tx_words[i].size() != 0) begin
        tb_error($sformatf("QSPI%0d: %0d TX words were never used", i, qspi_tx_words[i].size()));
      end
      foreach (flash_ref[i].mem[a]) begin
        flash_vif[i].peek(24'(a), data);
        check_eq($sformatf("flash %0d contents at 0x%06h", i, a), {24'b0, data},
                 {24'b0, flash_ref[i].mem[a]});
      end
    end
    tb_info($sformatf("traffic: %0d bytes written to L2, %0d bytes of L2 reads", bytes_to_l2,
                      bytes_from_l2));
  endtask
endclass
