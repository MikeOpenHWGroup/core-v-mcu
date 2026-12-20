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
//   - Data sent by a link partner, or predicted from the flash reference, must be written to the
//     L2 buffer of the matching RX channel.
//   - Every L2 access must match the next address of an active channel.
//   - Every event must be predicted, and every predicted event must occur.

// One DMA channel.
class udma_channel;
  string       name;
  int unsigned event_id;  // event line raised at the end of each transfer
  bit          is_rx;
  bit          fixed_size;  // the beat size is fixed, not taken from the CFG register
  int unsigned beat_bytes;

  typedef struct {
    logic [20:0] addr;
    int unsigned size;
    int unsigned beat;
  } transfer_t;

  transfer_t   pending [$];  // the first entry is in progress
  byte_q_t     rx_expected;  // RX: bytes that must be written to L2, in order
  bit          second_half = 1'b0;  // TX: an unaligned beat still needs its second word

  function new(string name, int unsigned event_id, bit is_rx, bit fixed_size,
               int unsigned beat_bytes);
    this.name       = name;
    this.event_id   = event_id;
    this.is_rx      = is_rx;
    this.fixed_size = fixed_size;
    this.beat_bytes = beat_bytes;
  endfunction

  function void start(logic [20:0] addr, int unsigned size, int unsigned beat);
    transfer_t t;
    t.addr = addr;
    t.size = size;
    t.beat = beat;
    pending.push_back(t);
  endfunction

  function bit busy();
    return pending.size() != 0;
  endfunction

  function void advance(int unsigned bytes);
    if (bytes >= pending[0].size) begin
      void'(pending.pop_front());
    end else begin
      pending[0].addr += 21'(bytes);
      pending[0].size -= bytes;
    end
  endfunction

  // TX: consume a word read at addr. Returns 0 if this channel did not need it.
  function bit match_read(logic [20:0] addr);
    logic [20:0] first;
    bit          crosses;
    if (!busy()) return 1'b0;
    first   = {pending[0].addr[20:2], 2'b00};
    crosses = (int'(pending[0].addr[1:0]) + pending[0].beat) > 4;
    if (!second_half) begin
      if (addr != first) return 1'b0;
      if (crosses) begin
        second_half = 1'b1;
        return 1'b1;
      end
    end else begin
      if (addr != first + 21'd4) return 1'b0;
      second_half = 1'b0;
    end
    advance(pending[0].beat);
    return 1'b1;
  endfunction
endclass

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
      8'h05: return {6'b0, wel, 1'b0};
      8'h35: return {6'b0, qe, 1'b0};
      8'h9F: begin
        case (idx % 3)
          0:       return 8'hC8;
          1:       return 8'h40;
          default: return 8'h18;
        endcase
      end
      8'h03, 8'h0B, 8'h6B: return read(address(bytes_out) + idx);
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
      8'h06: wel = 1'b1;
      8'h04: wel = 1'b0;
      8'h01: if (wel) begin
        qe  = (b.size() > 2) ? b[2][1] : 1'b0;
        wel = 1'b0;
      end
      8'h02, 8'h32: if (wel) begin
        base = address(b);
        for (int unsigned i = 4; i < b.size(); i++) begin
          int unsigned a;
          a = (base & 32'hFFFF_FF00) | ((base + i - 4) & 32'hFF);
          mem[a] = read(a) & b[i];
        end
        wel = 1'b0;
      end
      8'h20: if (wel) begin
        base = address(b) & 32'hFFFF_F000;
        for (int unsigned i = 0; i < 4096; i++) mem.delete(base + i);
        wel = 1'b0;
      end
      default: ;
    endcase
  endfunction
endclass

class udma_scoreboard;
  virtual udma_tb_apb_if apb_vif;
  virtual udma_l2_if     l2_vif;
  virtual udma_event_if event_vif;
  virtual udma_uart_if  uart_vif [2];
  virtual udma_i2c_if   i2c_vif [2];
  virtual udma_flash_if flash_vif [2];
  virtual udma_spi_if   spi_vif [2];

  realtime periph_period = 0;  // set by udma_tb_top

  // When set, channel traffic is not predicted. Used by csr_test, which starts channels only to
  // read back their registers.
  bit csr_mode = 1'b0;

  bit trace = 1'b0;  // print register writes and L2 accesses

  udma_channel channels [$];
  udma_channel uart_rx [2], uart_tx [2], qspi_rx [2], qspi_tx [2], qspi_cmd [2];
  udma_channel i2c_rx [2], i2c_tx [2];

  int unsigned expected_events [NumEvents];
  int unsigned actual_events [NumEvents];
  logic [127:0] idle_events;  // resting level of the lines that the DUT does not drive

  logic [31:0] shadow [logic [11:0]];  // last value written to each register

  // Expected pin activity
  byte_q_t                uart_tx_expected [2];
  bus_item_t              i2c_expected [2][$];
  word_q_t                qspi_tx_words [2];  // TX beats waiting for a TX_DATA command
  udma_flash_ref          flash_ref [2];
  byte_q_t                qspi_frame [2];     // bytes sent since chip select fell
  bit                     qspi_selected [2];
  bit                     qspi_to_spi [2];    // the frame is for the SPI device, not the flash
  byte_q_t                spi_expected [2];   // bytes the SPI device should receive
  bit                     i2c_started [2];    // predicted bus state

  int unsigned bytes_to_l2 = 0;
  int unsigned bytes_from_l2 = 0;

  function new();
    for (int i = 0; i < 2; i++) begin
      int unsigned u, q, c;
      u = 4 * (IdUart + i);
      q = 4 * (IdQspi + i);
      c = 4 * (IdI2c + i);
      uart_rx[i]  = new($sformatf("UART%0d RX", i), u, 1'b1, 1'b1, 1);
      uart_tx[i]  = new($sformatf("UART%0d TX", i), u + 1, 1'b0, 1'b1, 1);
      qspi_rx[i]  = new($sformatf("QSPI%0d RX", i), q, 1'b1, 1'b0, 4);
      qspi_tx[i]  = new($sformatf("QSPI%0d TX", i), q + 1, 1'b0, 1'b0, 4);
      qspi_cmd[i] = new($sformatf("QSPI%0d CMD", i), q + 2, 1'b0, 1'b1, 4);
      i2c_rx[i]   = new($sformatf("I2C%0d RX", i), c, 1'b1, 1'b1, 1);
      i2c_tx[i]   = new($sformatf("I2C%0d TX", i), c + 1, 1'b0, 1'b1, 1);
      channels.push_back(uart_rx[i]);
      channels.push_back(uart_tx[i]);
      channels.push_back(qspi_rx[i]);
      channels.push_back(qspi_tx[i]);
      channels.push_back(qspi_cmd[i]);
      channels.push_back(i2c_rx[i]);
      channels.push_back(i2c_tx[i]);
      flash_ref[i] = new();
      qspi_selected[i] = 1'b0;
      qspi_to_spi[i]   = 1'b0;
      i2c_started[i]   = 1'b0;
    end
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
        end
        check_events();
        check_pins();
        check_l2();
      end
    end
  endtask

  function void check_events();
    logic [127:0] ev;
    ev = event_vif.events ^ idle_events;
    // The filter is only started by csr_test, and its event lines are out of scope.
    if (csr_mode) ev[4*IdFilter +: 4] = '0;
    if (ev == '0) return;
    for (int unsigned i = 0; i < NumEvents; i++) begin
      if (ev[i]) begin
        actual_events[i]++;
        check_count++;
        if (actual_events[i] > expected_events[i]) begin
          tb_error($sformatf("unexpected event on line %0d", i));
        end
      end
    end
  endfunction

  function void check_l2();
    if (csr_mode) return;
    if (l2_vif.ro_req && l2_vif.ro_gnt) on_l2_read(l2_vif.ro_addr[20:0]);
    if (l2_vif.wo_req && l2_vif.wo_gnt) begin
      on_l2_write(l2_vif.wo_addr[20:0], l2_vif.wo_wdata, l2_vif.wo_be);
    end
  endfunction

  function void on_l2_read(logic [20:0] addr);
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

  function void on_l2_write(logic [20:0] addr, logic [31:0] data, logic [3:0] be);
    if (trace) tb_info($sformatf("L2 write 0x%06h = 0x%08h, be %04b", addr, data, be));
    if (be == 4'h0) tb_error("L2 write with no byte enabled");
    for (int unsigned b = 0; b < 4; b++) begin
      if (be[b]) on_l2_write_byte(addr + 21'(b), data[8*b +: 8] ^ {7'b0, l2_vif.fault_wdata});
    end
  endfunction

  function void on_l2_write_byte(logic [20:0] addr, logic [7:0] data);
    logic [7:0] exp;
    foreach (channels[i]) begin
      if (channels[i].is_rx && channels[i].busy() && channels[i].pending[0].addr == addr) begin
        bytes_to_l2++;
        if (channels[i].rx_expected.size() == 0) begin
          tb_error($sformatf("%s wrote 0x%02h, but no data was expected", channels[i].name, data));
        end else begin
          exp = channels[i].rx_expected.pop_front();
          check_eq($sformatf("%s data at L2 0x%06h", channels[i].name, addr), {24'b0, data},
                   {24'b0, exp});
        end
        channels[i].advance(1);
        return;
      end
    end
    tb_error($sformatf("L2 write at 0x%06h does not belong to an active RX channel", addr));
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
      while (spi_vif[i].received.size() != 0) begin
        logic [7:0] got, exp;
        got = spi_vif[i].received.pop_front();
        if (spi_expected[i].size() == 0) begin
          tb_error($sformatf("SPI device %0d received unexpected byte 0x%02h", i, got));
        end else begin
          exp = spi_expected[i].pop_front();
          check_eq($sformatf("SPI device %0d received byte", i), {24'b0, got}, {24'b0, exp});
        end
      end
      while (i2c_vif[i].observed.size() != 0) begin
        bus_item_t item;
        item = i2c_vif[i].observed.pop_front();
        on_i2c_item(i, item);
      end
    end
  endfunction

  function void on_i2c_item(int i, bus_item_t got);
    bus_item_t exp;
    if (i2c_expected[i].size() == 0) begin
      tb_error($sformatf("I2C%0d: unexpected bus activity (%s)", i, got.kind.name()));
      return;
    end
    exp = i2c_expected[i].pop_front();
    check_eq($sformatf("I2C%0d bus item kind", i), {30'b0, got.kind}, {30'b0, exp.kind});
    if (got.kind != exp.kind) return;
    if (got.kind == BusWrite) begin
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
    shadow[addr] = data;
    if (trace) tb_info($sformatf("APB write 0x%03h = 0x%08h", addr, data));
    slot   = int'(addr[11:7]);
    offset = addr[6:0];
    if (slot == 0 || csr_mode) return;
    id = slot - 1;
    if (id < IdQspi) begin
      int i;
      i = int'(id - IdUart);
      if (offset == UartSetup && !data[5]) set_uart_format(i, data);
      if (offset == RxCfg && data[4]) start_channel(uart_rx[i], slot, RxSaddr);
      if (offset == TxCfg && data[4]) begin
        start_channel(uart_tx[i], slot, TxSaddr);
        predict_uart_tx(i, slot);
      end
    end else if (id < IdI2c) begin
      int i;
      i = int'(id - IdQspi);
      if (offset == RxCfg && data[4]) start_channel(qspi_rx[i], slot, RxSaddr);
      if (offset == TxCfg && data[4]) begin
        start_channel(qspi_tx[i], slot, TxSaddr);
        collect_qspi_tx(i, slot);
      end
      if (offset == CmdCfg && data[4]) begin
        start_channel(qspi_cmd[i], slot, CmdSaddr);
        predict_qspi(i, slot);
      end
    end else if (id < IdSdio) begin
      int i;
      i = int'(id - IdI2c);
      if (offset == RxCfg && data[4]) start_channel(i2c_rx[i], slot, RxSaddr);
      if (offset == TxCfg && data[4]) begin
        start_channel(i2c_tx[i], slot, TxSaddr);
        predict_i2c(i, slot);
      end
    end
  endfunction

  // base is the channel's SADDR offset; SIZE and CFG follow it.
  function void start_channel(udma_channel ch, int unsigned slot, logic [6:0] base);
    logic [31:0] cfg;
    int unsigned beat;
    cfg  = get_shadow(slot, base + 7'h8);
    beat = ch.fixed_size ? ch.beat_bytes : (1 << cfg[2:1]);
    ch.start(21'(get_shadow(slot, base)), get_shadow(slot, base + 7'h4), beat);
    expected_events[ch.event_id]++;
  endfunction

  function byte_q_t read_buffer(int unsigned slot, logic [6:0] base);
    byte_q_t     q;
    logic [20:0] addr;
    addr = 21'(get_shadow(slot, base));
    for (int unsigned i = 0; i < get_shadow(slot, base + 7'h4); i++) begin
      q.push_back(l2_vif.mem.data[addr + 21'(i)]);
    end
    return q;
  endfunction

  function void set_uart_format(int i, logic [31:0] setup);
    uart_vif[i].bit_time   = periph_period * (setup[31:16] + 1);
    uart_vif[i].parity_en  = setup[0];
    uart_vif[i].data_bits  = 5 + 32'(setup[2:1]);
    uart_vif[i].two_stop   = setup[3];
    uart_vif[i].tx_enabled = setup[8];
  endfunction

  function void predict_uart_tx(int i, int unsigned slot);
    byte_q_t q;
    q = read_buffer(slot, TxSaddr);
    foreach (q[k]) uart_tx_expected[i].push_back(q[k] & (8'hFF >> (8 - uart_vif[i].data_bits)));
  endfunction

  // Called just before a link partner sends a character to the DUT.
  function void expect_uart_rx(int i, logic [7:0] data, bit bad_parity, bit to_dma);
    logic [31:0] irq_en, setup;
    irq_en = get_shadow(IdUart + i + 1, UartIrqEn);
    setup  = get_shadow(IdUart + i + 1, UartSetup);
    if (bad_parity) begin
      if (irq_en[1]) expected_events[4*(IdUart+i)+3]++;
    end else begin
      if (irq_en[0] && !setup[4]) expected_events[4*(IdUart+i)+2]++;
      if (to_dma) begin
        uart_rx[i].rx_expected.push_back(data & (8'hFF >> (8 - uart_vif[i].data_bits)));
      end
    end
  endfunction

  function void expect_i2c(int i, bus_kind_e kind, logic [7:0] data, logic nack);
    bus_item_t item;
    item.kind = kind;
    item.data = data;
    item.nack = nack;
    i2c_expected[i].push_back(item);
  endfunction

  // Decode an I2C command buffer into the expected bus activity.
  function void predict_i2c(int i, int unsigned slot);
    byte_q_t     q;
    int unsigned p, repeats;
    q       = read_buffer(slot, TxSaddr);
    p       = 0;
    repeats = 1;
    while (p < q.size()) begin
      logic [3:0] op;
      op = q[p][7:4];
      p++;
      case (op)
        4'h0: begin
          expect_i2c(i, BusStart, 8'h00, 1'b0);
          // The status event fires when the bus becomes busy, so not for a repeated START.
          if (!i2c_started[i]) expected_events[4*(IdI2c+i)+3]++;
          i2c_started[i] = 1'b1;
        end
        4'h2: begin
          expect_i2c(i, BusStop, 8'h00, 1'b0);
          i2c_started[i] = 1'b0;
        end
        4'h4, 4'h6: begin
          repeat (repeats) expect_i2c(i, BusRead, 8'h00, op == 4'h6);
          repeats = 1;
        end
        4'h8: begin
          repeat (repeats) begin
            if (p < q.size()) expect_i2c(i, BusWrite, q[p], 1'b0);
            p++;
          end
          repeats = 1;
        end
        4'hA: p++;
        4'hC: begin
          repeats = int'(q[p]);
          p++;
        end
        4'hE: p += 2;
        default: tb_error($sformatf("I2C%0d: command 0x%0h is not modelled", i, op));
      endcase
    end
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

  // Decode a QSPI command buffer against the flash reference.
  function void predict_qspi(int i, int unsigned slot);
    byte_q_t     q;
    logic [31:0] cmd;
    int unsigned rx_idx;
    q      = read_buffer(slot, CmdSaddr);
    rx_idx = 0;
    for (int unsigned p = 0; p + 3 < q.size(); p += 4) begin
      cmd = {q[p+3], q[p+2], q[p+1], q[p]};
      case (cmd[31:28])
        4'h0, 4'h4, 4'h5: ;  // configuration, dummy clocks and waits carry no data
        4'h1: begin
          qspi_frame[i].delete();
          qspi_selected[i] = 1'b1;
          rx_idx           = 0;
          qspi_to_spi[i]   = (cmd[1:0] == SpiDeviceCs);
          // Each flash is wired to the chip select with its instance number.
          if (int'(cmd[1:0]) != i && !qspi_to_spi[i]) begin
            tb_error($sformatf("QSPI%0d: no device on this CS", i));
          end
        end
        4'h2: push_frame(i, {16'h0, cmd[15:0]}, int'(cmd[20:16]) + 1);
        4'h6: predict_qspi_tx_data(i, cmd);
        4'h7: predict_qspi_rx_data(i, cmd, rx_idx);
        4'hC: begin
          if (!qspi_to_spi[i] || cmd[26]) begin
            tb_error($sformatf("QSPI%0d: this full-duplex command is not modelled", i));
          end
          predict_qspi_tx_data(i, cmd);
          predict_qspi_rx_data(i, cmd, rx_idx);
        end
        4'h9: begin
          if (cmd[0]) expected_events[4*(IdQspi+i)+3]++;
          if (!cmd[1] && qspi_selected[i]) begin
            if (qspi_to_spi[i]) begin
              foreach (qspi_frame[i][k]) spi_expected[i].push_back(qspi_frame[i][k]);
            end else begin
              flash_ref[i].finish(qspi_frame[i]);
            end
            qspi_selected[i] = 1'b0;
          end
        end
        default: tb_error($sformatf("QSPI%0d: command 0x%0h is not modelled", i, cmd[31:28]));
      endcase
    end
  endfunction

  // Append a word to the current frame, most significant byte first.
  function void push_frame(int i, logic [31:0] word, int unsigned bits);
    for (int b = int'(bits) - 8; b >= 0; b -= 8) qspi_frame[i].push_back(8'(word >> b));
  endfunction

  function int unsigned words_per_beat(logic [31:0] cmd);
    return 1 << cmd[22:21];
  endfunction

  function void predict_qspi_tx_data(int i, logic [31:0] cmd);
    int unsigned words, bits, wpb;
    logic [31:0] beat;
    words = int'(cmd[15:0]) + 1;
    bits  = int'(cmd[20:16]) + 1;
    wpb   = words_per_beat(cmd);
    beat  = '0;
    for (int unsigned w = 0; w < words; w++) begin
      if (w % wpb == 0) begin
        if (qspi_tx_words[i].size() == 0) begin
          tb_error($sformatf("QSPI%0d: TX_DATA needs more data than the TX channel holds", i));
          return;
        end
        beat = qspi_tx_words[i].pop_front();
      end
      push_frame(i, beat >> ((w % wpb) * (32 / wpb)), bits);
    end
  endfunction

  function void predict_qspi_rx_data(int i, logic [31:0] cmd, ref int unsigned rx_idx);
    int unsigned words, bits, wpb, beat_bytes;
    logic [31:0] beat, word;
    words      = int'(cmd[15:0]) + 1;
    bits       = int'(cmd[20:16]) + 1;
    wpb        = words_per_beat(cmd);
    beat       = '0;
    beat_bytes = qspi_rx[i].busy() ? qspi_rx[i].pending[$].beat : 4;
    for (int unsigned w = 0; w < words; w++) begin
      word = '0;
      for (int unsigned b = 0; b < bits / 8; b++) begin
        word = {word[23:0], qspi_to_spi[i] ? spi_response(rx_idx) :
                                             flash_ref[i].response(qspi_frame[i], rx_idx)};
        rx_idx++;
      end
      beat |= word << ((w % wpb) * (32 / wpb));
      if (w % wpb == wpb - 1) begin
        for (int unsigned b = 0; b < beat_bytes; b++) begin
          qspi_rx[i].rx_expected.push_back(beat[8*b +: 8]);
        end
        beat = '0;
      end
    end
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
      if (spi_expected[i].size() != 0) begin
        idle = 1'b0;
        if (verbose) tb_error($sformatf("SPI device %0d: %0d bytes never received", i,
                                        spi_expected[i].size()));
      end
      if (i2c_expected[i].size() != 0) begin
        idle = 1'b0;
        if (verbose) tb_error($sformatf("I2C%0d: %0d bus items never seen", i,
                                        i2c_expected[i].size()));
      end
    end
    foreach (expected_events[i]) begin
      if (actual_events[i] != expected_events[i]) begin
        idle = 1'b0;
        if (verbose) tb_error($sformatf("event line %0d: %0d events, expected %0d", i,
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
      check_eq($sformatf("UART%0d frame errors", i), uart_vif[i].frame_errors, 0);
      check_eq($sformatf("SPI device %0d frame errors", i), spi_vif[i].frame_errors, 0);
      check_eq($sformatf("I2C%0d SDA setup time errors", i), i2c_vif[i].setup_errors, 0);
    end
    check_eq("L2 protocol errors", l2_vif.protocol_errors, 0);
    tb_info($sformatf("traffic: %0d bytes written to L2, %0d bytes of L2 reads", bytes_to_l2,
                      bytes_from_l2));
  endtask
endclass
