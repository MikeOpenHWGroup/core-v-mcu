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
// Functional coverage: which features in the User Manual the DUT was made to use.
// Included by udma_tb_pkg.
//
// The scoreboard samples these covergroups when it sees the testbench program the DUT: register
// writes and reads on the APB, transfers it starts, and the QSPI and I2C commands those transfers
// carry. It also samples what happens on the UART, QSPI and I2C pins, either predicted (a UART
// byte with a parity error) or seen by a bus monitor (an I2C byte not acknowledged). A feature
// that no test uses shows up as an empty bin, including those that the scoreboard cannot predict
// yet. csr_test is left out: its register checks are not a use of the features.

typedef enum int unsigned {
  ChUartRx, ChUartTx, ChQspiRx, ChQspiTx, ChQspiCmd, ChI2cRx, ChI2cTx
} channel_e;

// How a received UART character is delivered
typedef enum int unsigned {
  RxToL2,           // written to L2 by the RX channel
  RxInterrupt,      // read from DATA after an interrupt
  RxPolled,         // read from DATA, RX_POLLING_EN set
  RxParitySilent,   // parity error, interrupt off
  RxParityInterrupt // parity error, interrupt on
} uart_delivery_e;

typedef enum int unsigned {
  ContSameBuffer,  // the channel uses the same buffer again
  ContNewBuffer,
  ContStopped,     // software has cleared CONTINUOUS
  ContCleared      // software stops the channel at once with CLR
} continuous_e;

class udma_coverage;

  // ------------------------------------------------------------------------------------------
  // uDMA core
  // ------------------------------------------------------------------------------------------
  // One sample for each transfer that is started. busy_channels does not count this one.
  covergroup cg_transfer with function sample(channel_e channel, int instance_id,
                                              logic [1:0] align, int unsigned size,
                                              bit continuous, bit queued,
                                              int unsigned busy_channels, bit ends_at_top);
    cp_channel: coverpoint channel;
    cp_instance: coverpoint instance_id {bins first = {0}; bins second = {1};}
    cp_align: coverpoint align {bins offset[] = {[0:3]};}
    cp_size: coverpoint size {
      bins one = {1};
      bins to_15 = {[2:15]};
      bins to_255 = {[16:255]};
      bins to_4095 = {[256:4095]};
      bins to_65535 = {[4096:65535]};
      bins over_16_bits = {[65536:$]};
    }
    cp_mode: coverpoint continuous {bins single = {0}; bins continuous = {1};}
    cp_queued: coverpoint queued {bins idle_channel = {0}; bins behind_another = {1};}
    cp_parallel: coverpoint busy_channels {
      bins alone = {0}; bins two_to_four = {[1:3]}; bins five_or_more = {[4:$]};
    }
    // The last byte of the buffer is the last byte of L2. Running past it is not covered: the
    // manual does not say what the address does there.
    cp_top_of_l2: coverpoint ends_at_top {bins ends_at_top = {1};}
    x_channel_instance: cross cp_channel, cp_instance;
    x_channel_align: cross cp_channel, cp_align;
  endgroup

  // The QSPI data channels are the only ones with a choice of DATASIZE.
  covergroup cg_datasize with function sample(bit is_rx, int unsigned beat, logic [1:0] align,
                                              bit partial);
    cp_direction: coverpoint is_rx {bins tx = {0}; bins rx = {1};}
    cp_beat: coverpoint beat {bins bytes_1 = {1}; bins bytes_2 = {2}; bins bytes_4 = {4};}
    cp_align: coverpoint align {bins offset[] = {[0:3]};}
    cp_last_beat: coverpoint partial {bins full = {0}; bins partial = {1};}
    x_beat_align: cross cp_direction, cp_beat, cp_align;
    x_last_beat: cross cp_direction, cp_beat, cp_last_beat {
      ignore_bins impossible = binsof(cp_beat.bytes_1) && binsof(cp_last_beat.partial);
    }
  endgroup

  // What happens at the end of a buffer in continuous mode, or when software writes CLR
  covergroup cg_continuous with function sample(channel_e channel, continuous_e next);
    cp_channel: coverpoint channel;
    cp_next: coverpoint next {
      bins same_buffer = {ContSameBuffer}; bins new_buffer = {ContNewBuffer};
      bins stopped = {ContStopped};
    }
    cp_cleared: coverpoint channel iff (next == ContCleared) {
      bins uart_rx = {ChUartRx}; bins uart_tx = {ChUartTx}; bins qspi_rx = {ChQspiRx};
    }
    x_channel_next: cross cp_channel, cp_next;
  endgroup

  covergroup cg_event with function sample(event_e source, int instance_id);
    cp_source: coverpoint source {ignore_bins unused = {EvI2cUnused};}
    cp_instance: coverpoint instance_id {bins first = {0}; bins second = {1};}
    x_source_instance: cross cp_source, cp_instance;
  endgroup

  // ------------------------------------------------------------------------------------------
  // UART
  // ------------------------------------------------------------------------------------------
  // One sample for each write to UART_SETUP that enables the UART or empties its RX FIFO. A write
  // that empties the FIFO changes no other field, so only the other writes count for the format.
  covergroup cg_uart_setup with function sample(logic [31:0] setup);
    cp_bits: coverpoint setup[2:1] iff (setup[9:8] != 0 && !setup[5]) {
      bins bits_5 = {0}; bins bits_6 = {1}; bins bits_7 = {2}; bins bits_8 = {3};
    }
    cp_parity: coverpoint setup[0] iff (setup[9:8] != 0 && !setup[5]) {
      bins off = {0}; bins on = {1};
    }
    cp_stop: coverpoint setup[3] iff (setup[9:8] != 0 && !setup[5]) {
      bins one = {0}; bins two = {1};
    }
    cp_enable: coverpoint setup[9:8] iff (!setup[5]) {
      bins tx_only = {1}; bins rx_only = {2}; bins both = {3};
    }
    cp_div: coverpoint setup[31:16] iff (setup[9:8] != 0 && !setup[5]) {
      bins to_255 = {[42:255]}; bins over_8_bits = {[256:65535]};
    }
    cp_clean_fifo: coverpoint setup[5] {bins clean = {1};}
    x_format: cross cp_bits, cp_parity, cp_stop;
  endgroup

  // One sample for each write to UART_SETUP that enables the UART. baud is the rate in UartBauds
  // that DIV was calculated for, or 0. The report lists the combinations that were run.
  covergroup cg_uart_baud with function sample(int unsigned baud, bit parity, bit two_stop);
    cp_baud: coverpoint baud {
      bins baud_300 = {300}; bins baud_2400 = {2400}; bins baud_9600 = {9600};
      bins baud_19200 = {19200}; bins baud_38400 = {38400}; bins baud_57600 = {57600};
      bins baud_115200 = {115200};
    }
    cp_parity: coverpoint parity {bins off = {0}; bins on = {1};}
    cp_stop: coverpoint two_stop {bins one = {0}; bins two = {1};}
    x_combination: cross cp_baud, cp_parity, cp_stop;
  endgroup

  // One sample for each character sent to the DUT
  covergroup cg_uart_rx with function sample(uart_delivery_e delivery, bit tx_active);
    cp_delivery: coverpoint delivery;
    cp_duplex: coverpoint tx_active {bins rx_alone = {0}; bins during_tx = {1};}
  endgroup

  // One sample for each character sent with a random gap before it, in sixteenths of a bit
  covergroup cg_uart_gap with function sample(int unsigned sixteenths);
    cp_gap: coverpoint sixteenths {
      bins back_to_back = {0}; bins under_a_bit = {[1:15]}; bins one_to_ten_bits = {[16:160]};
    }
  endgroup

  // One sample for each read of ERROR
  covergroup cg_uart_error with function sample(logic [1:0] flags);
    cp_parity_error: coverpoint flags[1] {bins clear = {0}; bins set = {1};}
    cp_overflow: coverpoint flags[0] {bins clear = {0}; bins set = {1};}
  endgroup

  // One sample for each character that the DUT dropped with an RX overflow
  covergroup cg_uart_overflow with function sample(bit rx_dma_active);
    cp_path: coverpoint rx_dma_active {bins to_data_register = {0}; bins to_l2 = {1};}
  endgroup

  // ------------------------------------------------------------------------------------------
  // QSPI
  // ------------------------------------------------------------------------------------------
  covergroup cg_spi_cmd with function sample(spi_cmd_e cmd, int instance_id);
    cp_cmd: coverpoint cmd;
    cp_instance: coverpoint instance_id {bins first = {0}; bins second = {1};}
    x_cmd_instance: cross cp_cmd, cp_instance;
  endgroup

  covergroup cg_spi_cfg with function sample(logic [31:0] cmd);
    cp_cpol_cpha: coverpoint cmd[9:8] {
      bins mode_0 = {0}; bins mode_1 = {1}; bins mode_2 = {2}; bins mode_3 = {3};
    }
    cp_clkdiv: coverpoint cmd[7:0] {
      bins zero = {0}; bins one = {1}; bins to_7 = {[2:7]}; bins to_127 = {[8:127]};
      bins over_7_bits = {[128:255]};
    }
  endgroup

  covergroup cg_spi_sot with function sample(logic [31:0] cmd);
    cp_cs: coverpoint cmd[1:0] {bins cs[] = {[0:3]};}
    cp_cs_wait: coverpoint cmd[15:8] {
      bins zero = {0}; bins to_254 = {[1:254]}; bins max = {255};
    }
  endgroup

  covergroup cg_spi_eot with function sample(logic [31:0] cmd);
    cp_event: coverpoint cmd[0] {bins no_event = {0}; bins with_event = {1};}
    cp_cs: coverpoint cmd[1] {bins bit_0 = {0}; bins bit_1 = {1};}
    x_event_cs: cross cp_event, cp_cs;
  endgroup

  // BITS_WORD holds the number of bits minus one. SEND_CMD always sends the MSB first.
  covergroup cg_spi_send_cmd with function sample(logic [31:0] cmd);
    cp_lanes: coverpoint cmd[27] {bins single = {0}; bins quad = {1};}
    cp_bits: coverpoint cmd[19:16] {bins bits_8 = {7}; bins bits_16 = {15};}
    x_lanes_bits: cross cp_lanes, cp_bits;
  endgroup

  // TX_DATA, RX_DATA and FULL_DUPL. Full duplex has no quad mode.
  covergroup cg_spi_data with function sample(spi_cmd_e cmd, bit quad, bit lsb_first,
                                              logic [1:0] packing, logic [4:0] bits_word,
                                              int unsigned words);
    cp_cmd: coverpoint cmd {
      bins tx = {SpiTxData}; bins rx = {SpiRxData}; bins full_duplex = {SpiFullDupl};
    }
    cp_lanes: coverpoint quad {bins single = {0}; bins quad = {1};}
    cp_order: coverpoint lsb_first {bins msb_first = {0}; bins lsb_first = {1};}
    cp_packing: coverpoint packing {
      bins words_1 = {0}; bins words_2 = {1}; bins words_4 = {2};
    }
    cp_bits: coverpoint bits_word {
      bins bits_8 = {7}; bins bits_16 = {15}; bins bits_32 = {31};
    }
    cp_words: coverpoint words {
      bins one = {1}; bins to_255 = {[2:255]}; bins to_4095 = {[256:4095]};
      bins to_65535 = {[4096:65535]}; bins max = {65536};
    }
    x_lanes_order: cross cp_cmd, cp_lanes, cp_order {
      ignore_bins no_quad_duplex = binsof(cp_cmd.full_duplex) && binsof(cp_lanes.quad);
    }
    x_packing: cross cp_cmd, cp_packing;
    x_bits: cross cp_cmd, cp_bits;
  endgroup

  // For an event, WAIT_CYC holds the number of one of the four event lines.
  covergroup cg_spi_wait with function sample(logic [31:0] cmd);
    cp_type: coverpoint cmd[9:8] {bins for_event = {0}; bins for_cycles = {1};}
    cp_event: coverpoint cmd[1:0] iff (cmd[9:8] == 0) {bins line[] = {[0:3]};}
    cp_cycles: coverpoint cmd[7:0] iff (cmd[9:8] == 1) {
      bins zero = {0}; bins to_254 = {[1:254]}; bins max = {255};
    }
  endgroup

  covergroup cg_spi_rpt with function sample(logic [31:0] cmd);
    cp_count: coverpoint cmd[15:0] {
      bins zero = {0}; bins one = {1}; bins to_255 = {[2:255]}; bins over_8_bits = {[256:65535]};
    }
  endgroup

  covergroup cg_spi_rx_check with function sample(logic [31:0] cmd);
    cp_lanes: coverpoint cmd[27] {bins single = {0}; bins quad = {1};}
    cp_order: coverpoint cmd[26] {bins msb_first = {0}; bins lsb_first = {1};}
    cp_bits: coverpoint cmd[19:16] {bins bits_8 = {7}; bins bits_16 = {15};}
  endgroup

  // One sample for each RX_CHECK that a loop runs
  covergroup cg_spi_check_result with function sample(logic [1:0] check, bit matched);
    cp_check: coverpoint check {
      bins all_bits = {0}; bins only_ones = {1}; bins only_zeros = {2}; bins different = {3};
    }
    cp_result: coverpoint matched {bins no_match = {0}; bins match = {1};}
    x_check_result: cross cp_check, cp_result;
  endgroup

  // One sample for each loop, when it ends
  covergroup cg_spi_loop with function sample(int unsigned commands, bit matched);
    cp_commands: coverpoint commands {bins commands[] = {[1:6]};}
    cp_end: coverpoint matched {bins count_reached = {0}; bins match = {1};}
  endgroup

  // One sample for each read of STATUS after the commands have finished
  covergroup cg_spi_status with function sample(spi_status_e status);
    cp_status: coverpoint status;
  endgroup

  covergroup cg_spi_setup_ucs with function sample(logic [31:0] cmd);
    cp_direction: coverpoint cmd[27] {bins rx = {0}; bins tx = {1};}
    cp_beat: coverpoint cmd[26:25] {bins bytes_1 = {0}; bins bytes_2 = {1}; bins bytes_4 = {2};}
    x_direction_beat: cross cp_direction, cp_beat;
  endgroup

  // ------------------------------------------------------------------------------------------
  // I2C
  // ------------------------------------------------------------------------------------------
  covergroup cg_i2c_cmd with function sample(i2c_cmd_e cmd, int instance_id);
    cp_cmd: coverpoint cmd;
    cp_instance: coverpoint instance_id {bins first = {0}; bins second = {1};}
    x_cmd_instance: cross cp_cmd, cp_instance;
  endgroup

  covergroup cg_i2c_start with function sample(bit repeated);
    cp_kind: coverpoint repeated {bins first = {0}; bins repeated = {1};}
  endgroup

  // The first byte after a START. 11110xx is the first part of a 10-bit address.
  covergroup cg_i2c_address with function sample(logic [7:0] address);
    cp_length: coverpoint address[7:3] {bins bits_7 = {[0:29], 31}; bins bits_10 = {30};}
    cp_direction: coverpoint address[0] {bins write = {0}; bins read = {1};}
  endgroup

  // The command that follows a repeat, and its count
  covergroup cg_i2c_rpt with function sample(int unsigned count, i2c_cmd_e target);
    cp_count: coverpoint count {
      bins zero = {0}; bins one = {1}; bins to_127 = {[2:127]}; bins to_254 = {[128:254]};
      bins max = {255};
    }
    cp_target: coverpoint target {bins write = {I2cWr}; bins read_ack = {I2cRdAck};}
  endgroup

  covergroup cg_i2c_cfg with function sample(int unsigned divider);
    cp_div: coverpoint divider {
      bins min = {4}; bins to_15 = {[5:15]}; bins to_255 = {[16:255]};
      bins over_8_bits = {[256:65535]};
    }
  endgroup

  covergroup cg_i2c_wait with function sample(int unsigned count);
    cp_count: coverpoint count {bins zero = {0}; bins to_254 = {[1:254]}; bins max = {255};}
  endgroup

  covergroup cg_i2c_wait_ev with function sample(logic [1:0] line);
    cp_event: coverpoint line {bins line[] = {[0:3]};}
  endgroup

  // Seen on the bus: did the target acknowledge?
  covergroup cg_i2c_ack with function sample(bit nack);
    cp_write: coverpoint nack {bins acknowledged = {0}; bins not_acknowledged = {1};}
  endgroup

  // One sample for each read of STATUS
  covergroup cg_i2c_status with function sample(logic [1:0] status);
    cp_busy: coverpoint status[0] {bins clear = {0}; bins set = {1};}
    cp_arbitration_lost: coverpoint status[1] {bins clear = {0}; bins set = {1};}
  endgroup

  // One sample for each write of 1 to SETUP.RESET
  covergroup cg_i2c_reset with function sample(bit during_transfer);
    cp_when: coverpoint during_transfer {bins idle = {0}; bins during_transfer = {1};}
  endgroup

  // The bit before which the target stretched the clock
  covergroup cg_i2c_stretch with function sample(int unsigned bit_no);
    cp_bit: coverpoint bit_no {
      bins first = {0}; bins later = {[1:7]}; bins acknowledge = {8};
    }
  endgroup

  // Another controller sent a START together with the DUT.
  covergroup cg_i2c_arbitration with function sample(i2c_arbitration_e result);
    cp_result: coverpoint result;
  endgroup

  // ------------------------------------------------------------------------------------------
  // Filter
  // ------------------------------------------------------------------------------------------
  covergroup cg_filter with function sample(filter_au_cfg_t au, int unsigned size_a,
                                            int unsigned size_out, int unsigned count,
                                            logic [1:0] align_a, logic [1:0] align_out);
    cp_mode: coverpoint au.mode;
    cp_signed: coverpoint au.use_signed {bins is_unsigned = {0}; bins is_signed = {1};}
    cp_shift: coverpoint au.shift {bins none = {0}; bins to_31 = {[1:31]};}
    cp_size_a: coverpoint size_a {bins bytes_1 = {0}; bins bytes_2 = {1}; bins bytes_4 = {2};}
    cp_size_out: coverpoint size_out {
      bins bytes_1 = {0}; bins bytes_2 = {1}; bins bytes_4 = {2};
    }
    cp_count: coverpoint count {bins one = {1}; bins more = {[2:$]};}
    cp_align_a: coverpoint align_a {bins offset[] = {[0:3]};}
    cp_align_out: coverpoint align_out {bins offset[] = {[0:3]};}
    x_mode_signed: cross cp_mode, cp_signed;
    x_signed_shift: cross cp_signed, cp_shift;
    x_signed_size: cross cp_signed, cp_size_a;
  endgroup

  // The second operand, in the modes that read it from L2
  covergroup cg_filter_b with function sample(int unsigned size_b, bit use_signed);
    cp_size: coverpoint size_b {bins bytes_1 = {0}; bins bytes_2 = {1}; bins bytes_4 = {2};}
    cp_signed: coverpoint use_signed {bins is_unsigned = {0}; bins is_signed = {1};}
    x_size_signed: cross cp_size, cp_signed;
  endgroup

  // One sample for each operation that accumulates, or reads its operands in windows
  covergroup cg_filter_windows with function sample(bit accumulates, bit two_operands,
                                                    filter_address_e address_a,
                                                    filter_address_e address_b,
                                                    int unsigned length, int unsigned windows);
    cp_accumulates: coverpoint accumulates {bins no = {0}; bins yes = {1};}
    cp_address_a: coverpoint address_a {ignore_bins not_tested = {Filter2D};}
    cp_address_b: coverpoint address_b iff (two_operands) {ignore_bins not_tested = {Filter2D};}
    cp_length: coverpoint length {bins short_window[] = {[1:3]}; bins longer = {[4:$]};}
    cp_windows: coverpoint windows {bins one = {1}; bins more = {[2:$]};}
    x_address_length: cross cp_address_a, cp_length;
  endgroup

  // One sample for each operation that uses the threshold unit
  covergroup cg_filter_threshold with function sample(filter_threshold_t th, bit two_operands,
                                                      bit use_signed, int unsigned ones,
                                                      int unsigned last_ones, bit queued);
    cp_operands: coverpoint two_operands {bins one = {0}; bins two = {1};}
    cp_size: coverpoint th.datasize {
      bins bytes_1 = {0}; bins bytes_2 = {1}; bins bytes_4 = {2};
    }
    cp_signed: coverpoint use_signed {bins is_unsigned = {0}; bins is_signed = {1};}
    cp_count: coverpoint {th.count_en, ones >= 32'(th.count_goal)} {
      bins off = {2'b00, 2'b01}; bins goal_missed = {2'b10}; bins goal_reached = {2'b11};
    }
    // COUNT is what the last operation left in BINCU_VAL.
    cp_same_count: coverpoint last_ones == 32'(th.count_goal) iff (th.count_en) {
      bins no = {0}; bins yes = {1};
    }
    cp_output: coverpoint th.count_only {bins to_l2 = {0}; bins count_only = {1};}
    // Started while another operation was running
    cp_queued: coverpoint queued iff (th.count_only) {bins no = {0}; bins yes = {1};}
    x_operands_count: cross cp_operands, cp_count;
    x_operands_output: cross cp_operands, cp_output;
    x_size_signed: cross cp_size, cp_signed;
  endgroup

  local bit          i2c_has_repeat [2] = '{1'b0, 1'b0};  // the last command was a repeat
  local bit          i2c_is_address [2] = '{1'b0, 1'b0};  // the next byte written is an address
  local int unsigned i2c_operand_no [2] = '{0, 0};
  local logic [7:0]  i2c_last_operand [2] = '{8'h0, 8'h0};

  function new();
    cg_transfer      = new();
    cg_datasize      = new();
    cg_continuous    = new();
    cg_event         = new();
    cg_uart_setup    = new();
    cg_uart_baud     = new();
    cg_uart_gap      = new();
    cg_uart_rx       = new();
    cg_uart_error    = new();
    cg_uart_overflow = new();
    cg_spi_cmd       = new();
    cg_spi_cfg       = new();
    cg_spi_sot       = new();
    cg_spi_eot       = new();
    cg_spi_send_cmd  = new();
    cg_spi_data      = new();
    cg_spi_wait      = new();
    cg_spi_rpt       = new();
    cg_spi_rx_check  = new();
    cg_spi_check_result = new();
    cg_spi_loop      = new();
    cg_spi_status    = new();
    cg_spi_setup_ucs = new();
    cg_i2c_cmd       = new();
    cg_i2c_start     = new();
    cg_i2c_address   = new();
    cg_i2c_rpt       = new();
    cg_i2c_cfg       = new();
    cg_i2c_wait      = new();
    cg_i2c_wait_ev   = new();
    cg_i2c_ack       = new();
    cg_i2c_status    = new();
    cg_i2c_reset     = new();
    cg_i2c_stretch   = new();
    cg_i2c_arbitration = new();
    cg_filter        = new();
    cg_filter_b      = new();
    cg_filter_windows = new();
    cg_filter_threshold = new();
  endfunction

  function void transfer(channel_e channel, int i, l2_addr_t addr, int unsigned size,
                         int unsigned beat, bit continuous, bit queued,
                         int unsigned busy_channels);
    cg_transfer.sample(channel, i, addr[1:0], size, continuous, queued, busy_channels,
                       32'(addr) + size == L2Bytes);
    if (channel inside {ChQspiRx, ChQspiTx}) begin
      cg_datasize.sample(channel == ChQspiRx, beat, addr[1:0], size % beat != 0);
    end
  endfunction

  function void filter(filter_au_cfg_t au, bit two_operands, int unsigned size_a,
                       int unsigned size_b, int unsigned size_out, int unsigned count,
                       logic [1:0] align_a, logic [1:0] align_out);
    cg_filter.sample(au, size_a, size_out, count, align_a, align_out);
    if (two_operands) cg_filter_b.sample(size_b, au.use_signed);
  endfunction

  function void filter_windows(bit accumulates, bit two_operands, filter_address_e address_a,
                               filter_address_e address_b, int unsigned length,
                               int unsigned windows);
    cg_filter_windows.sample(accumulates, two_operands, address_a, address_b, length, windows);
  endfunction

  function void filter_threshold(filter_threshold_t th, bit two_operands, bit use_signed,
                                 int unsigned ones, int unsigned last_ones, bit queued);
    cg_filter_threshold.sample(th, two_operands, use_signed, ones, last_ones, queued);
  endfunction

  function void spi_command(int i, logic [31:0] cmd);
    spi_cmd_e op;
    op = spi_op(cmd);
    cg_spi_cmd.sample(op, i);
    case (op)
      SpiCfg:      cg_spi_cfg.sample(cmd);
      SpiSot:      cg_spi_sot.sample(cmd);
      SpiEot:      cg_spi_eot.sample(cmd);
      SpiSendCmd:  cg_spi_send_cmd.sample(cmd);
      SpiTxData, SpiRxData, SpiFullDupl: begin
        cg_spi_data.sample(op, spi_qpi(cmd), spi_lsb(cmd), cmd[22:21], cmd[20:16],
                           spi_words(cmd));
      end
      SpiWait:     cg_spi_wait.sample(cmd);
      SpiRpt:      cg_spi_rpt.sample(cmd);
      SpiRxCheck:  cg_spi_rx_check.sample(cmd);
      SpiSetupUcs: cg_spi_setup_ucs.sample(cmd);
      default: ;
    endcase
  endfunction

  // One I2C command. repeats is the count of the I2C_CMD_RPT before it, or 1, and started is the
  // bus state.
  function void i2c_command(int i, i2c_cmd_e op, int unsigned repeats, bit started);
    cg_i2c_cmd.sample(op, i);
    if (i2c_has_repeat[i]) cg_i2c_rpt.sample(repeats, op);
    i2c_has_repeat[i] = (op == I2cRpt);
    i2c_operand_no[i] = 0;
    if (op == I2cStart) begin
      cg_i2c_start.sample(started);
      i2c_is_address[i] = 1'b1;
    end
  endfunction

  // One of the bytes that follow a command
  function void i2c_operand(int i, i2c_cmd_e op, logic [7:0] data);
    case (op)
      I2cWr: begin
        if (i2c_is_address[i]) cg_i2c_address.sample(data);
        i2c_is_address[i] = 1'b0;
      end
      I2cWait: cg_i2c_wait.sample(32'(data));
      I2cCfg: begin
        if (i2c_operand_no[i] == 1) cg_i2c_cfg.sample({16'h0, i2c_last_operand[i], data});
      end
      default: ;
    endcase
    i2c_last_operand[i] = data;
    i2c_operand_no[i]++;
  endfunction
endclass
