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
// Testbench package: types, address map, reporting, register model, coverage, scoreboard
// and environment.
//
// The interfaces import this package, so it is compiled before them. Its classes refer to the
// interfaces as "virtual interface", which does not need the interface to be compiled first.

package udma_tb_pkg;

  // --------------------------------------------------------------------------------------------
  // Types and constants that the interfaces use too
  // --------------------------------------------------------------------------------------------
  typedef enum logic [1:0] {BusStart, BusStop, BusWrite, BusRead} bus_kind_e;

  typedef struct packed {
    bus_kind_e  kind;
    logic [7:0] data;
    logic       nack;  // level of the acknowledge bit
  } bus_item_t;

  // Each QSPI port has a flash on the chip select with the port's number, and an SPI device that
  // answers on the other three. The tests use this one unless the choice matters.
  localparam logic [1:0] SpiDeviceCs = 2'd3;

  // Byte n of every frame that the SPI device sends. No two of 256 bytes in a row are the same.
  function automatic logic [7:0] spi_response(int unsigned n);
    return 8'(n * 29 + 194);
  endfunction

  // What the SPI device sends while it plays a busy flash: the busy bit is bit 0, which is 0 in
  // spi_response(0).
  localparam logic [7:0] SpiBusy = 8'h03;

  // What the scoreboard expects on the pins of a QSPI port, in order
  typedef enum logic [1:0] {PinSelect, PinWord, PinDummy, PinDeselect} spi_pin_e;

  typedef struct {
    spi_pin_e    kind;
    int unsigned wait_clocks;  // at least this many SPI clocks after the item before
    // PinSelect: a chip select falls
    logic [1:0]  cs;
    bit          cpol;
    bit          cpha;
    realtime     period;       // of the SPI clock
    // PinWord and PinDummy
    int unsigned clocks;
    // PinWord. In full duplex, both sides send.
    int unsigned bits;
    bit          quad;
    bit          lsb_first;
    bit          dut_sends;
    bit          device_sends;
    logic [31:0] sent;         // the word that the DUT must send
    logic [31:0] reply;        // the word that the device sends
  } spi_pin_t;

  // A class for the same reason as udma_l2_mem below
  class udma_spi_plan;
    spi_pin_t items [$];
  endclass

  // udma_subsystem's L2_ADDR_WIDTH (word address bits), as soc_domain sets it in the SoC.
  // Byte addresses, and so the channels' SADDR registers, have two more bits.
  localparam int unsigned L2AddrWidth = 17;
  localparam int unsigned L2ByteAddrWidth = L2AddrWidth + 2;
  localparam int unsigned L2Bytes = 1 << L2ByteAddrWidth;
  localparam logic [31:0] L2AddrMask = 32'(L2Bytes - 1);
  // L2 in the SoC memory map. The DUT keeps only the low L2ByteAddrWidth bits of an address.
  localparam logic [31:0] L2Base = 32'h1C00_0000;
  typedef logic [L2ByteAddrWidth-1:0] l2_addr_t;

  // L2 storage. It is a class because Verilator compares every variable of a virtual interface on
  // every time step, which is far too slow for an array of this size.
  class udma_l2_mem;
    logic [7:0] data [L2Bytes];
  endclass

  // --------------------------------------------------------------------------------------------
  // Address map and commands
  // --------------------------------------------------------------------------------------------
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
  // Filter. Each of its channels has an ADD register, then CFG, LEN0, LEN1 and LEN2.
  localparam logic [6:0] FilterTxCh0 = 7'h00;  // operand A
  localparam logic [6:0] FilterTxCh1 = 7'h14;  // operand B
  localparam logic [6:0] FilterRxCh = 7'h28;   // the results
  localparam logic [6:0] FilterAuCfg = 7'h3C;
  localparam logic [6:0] FilterAuReg0 = 7'h40;
  localparam logic [6:0] FilterAuReg1 = 7'h44;
  localparam logic [6:0] FilterBincuTh = 7'h48;
  localparam logic [6:0] FilterBincuCnt = 7'h4C;
  localparam logic [6:0] FilterBincuSetup = 7'h50;
  localparam logic [6:0] FilterBincuVal = 7'h54;
  localparam logic [6:0] FilterFilt = 7'h58;
  localparam logic [6:0] FilterCmd = 7'h5C;
  localparam logic [6:0] FilterStatus = 7'h60;

  localparam logic [31:0] CfgEn = 32'h10;

  // --------------------------------------------------------------------------------------------
  // DUT encodings
  // --------------------------------------------------------------------------------------------
  // The four event lines of each peripheral, in the order of the lines. I2C line 2 is not used.
  typedef enum int unsigned {
    EvUartRxDone, EvUartTxDone, EvUartCharReceived, EvUartError,
    EvQspiRxDone, EvQspiTxDone, EvQspiCmdDone, EvQspiEndOfTransfer,
    EvI2cRxDone, EvI2cTxDone, EvI2cUnused, EvI2cBusBusy
  } event_e;

  // The event line, out of NumEvents, of event ev of peripheral id. Lines 4*id to 4*id+3 belong
  // to peripheral id, and event_e lists those four lines for each kind of peripheral.
  function automatic int unsigned event_line(int unsigned id, event_e ev);
    return 4 * id + int'(ev) % 4;
  endfunction

  // UART_SETUP fields, named as in the User Manual
  typedef struct packed {
    logic [15:0] div;
    logic [5:0]  unused_15_10;
    logic        en_rx;
    logic        en_tx;
    logic [1:0]  unused_7_6;
    logic        rx_clean_fifo;
    logic        rx_polling_en;
    logic        stop_bits;  // 0: one, 1: two
    logic [1:0]  bits;       // data bits minus 5
    logic        parity_en;
  } uart_setup_t;

  // The highest baud rate that the User Manual supports, and the rates that the tests use
  localparam int unsigned UartMaxBaud = 115200;
  localparam int unsigned UartBauds [7] = '{300, 2400, 9600, 19200, 38400, 57600, 115200};

  // SPI_CMD encodings
  typedef enum logic [3:0] {
    SpiCfg = 4'h0, SpiSot = 4'h1, SpiSendCmd = 4'h2, SpiDummy = 4'h4, SpiWait = 4'h5,
    SpiTxData = 4'h6, SpiRxData = 4'h7, SpiRpt = 4'h8, SpiEot = 4'h9, SpiRptEnd = 4'hA,
    SpiRxCheck = 4'hB, SpiFullDupl = 4'hC, SpiSetupUca = 4'hD, SpiSetupUcs = 4'hE
  } spi_cmd_e;

  // Fields of a QSPI command, named as in the User Manual. Each applies only to the commands
  // that have the field.
  function automatic spi_cmd_e spi_op(logic [31:0] cmd);
    return spi_cmd_e'(cmd[31:28]);
  endfunction

  function automatic bit spi_qpi(logic [31:0] cmd);  // quad lanes
    return cmd[27];
  endfunction

  function automatic bit spi_lsb(logic [31:0] cmd);  // least significant bit first
    return cmd[26];
  endfunction

  // WORD_PER_TRANSF: words per uDMA access, 1, 2 or 4
  function automatic int unsigned spi_words_per_beat(logic [31:0] cmd);
    return 1 << cmd[22:21];
  endfunction

  // BITS_WORD: the RTL takes the field as the number of bits minus one
  function automatic int unsigned spi_word_bits(logic [31:0] cmd);
    return int'(cmd[20:16]) + 1;
  endfunction

  // SIZE: the field is the number of words minus one
  function automatic int unsigned spi_words(logic [31:0] cmd);
    return int'(cmd[15:0]) + 1;
  endfunction

  function automatic logic [15:0] spi_command_data(logic [31:0] cmd);  // SEND_CMD
    return cmd[15:0];
  endfunction

  function automatic logic [1:0] spi_cs(logic [31:0] cmd);  // SOT
    return cmd[1:0];
  endfunction

  // SOT: CS_WAIT, in SPI clocks
  function automatic int unsigned spi_cs_wait(logic [31:0] cmd);
    return 32'(cmd[15:8]);
  endfunction

  // SEND_CMD and RX_CHECK: BITS_WORD has only four bits, because their words have up to 16 bits
  function automatic int unsigned spi_short_word_bits(logic [31:0] cmd);
    return 32'(cmd[19:16]) + 1;
  endfunction

  function automatic bit spi_wait_is_event(logic [31:0] cmd);  // WAIT: WAIT_TYPE is 0
    return cmd[9:8] == 2'd0;
  endfunction

  function automatic int unsigned spi_wait_cycles(logic [31:0] cmd);  // WAIT
    return 32'(cmd[7:0]);
  endfunction

  function automatic int unsigned spi_repeats(logic [31:0] cmd);  // RPT: RPT_CNT
    return 32'(cmd[15:0]);
  endfunction

  // RX_CHECK: does the received word match COMP_DATA, for this CHECK_TYPE?
  function automatic bit spi_check_matches(logic [31:0] cmd, logic [15:0] received);
    logic [15:0] comp;
    comp = cmd[15:0];
    case (cmd[25:24])
      2'd0:    return received == comp;
      2'd1:    return (received & comp) == comp;   // every 1 in COMP_DATA is received as 1
      2'd2:    return (received | comp) == comp;   // every 0 in COMP_DATA is received as 0
      default: return (received & comp) != comp;   // some 1 in COMP_DATA is received as 0
    endcase
  endfunction

  function automatic bit spi_setup_tx(logic [31:0] cmd);  // SETUP_UCA and SETUP_UCS: TX_RXN
    return cmd[27];
  endfunction

  // QSPI STATUS values, named as in the User Manual
  typedef enum logic [1:0] {
    StatNone = 2'd0, StatMatched = 2'd1, StatNotMatched = 2'd2
  } spi_status_e;

  function automatic bit spi_keep_cs(logic [31:0] cmd);  // EOT: KEEP_CHIP_SELECT
    return cmd[1];
  endfunction

  function automatic bit spi_event_gen(logic [31:0] cmd);  // EOT: EVENT_GEN
    return cmd[0];
  endfunction

  // I2C_CMD encodings
  typedef enum logic [3:0] {
    I2cStart = 4'h0, I2cWaitEv = 4'h1, I2cStop = 4'h2, I2cRdAck = 4'h4, I2cRdNack = 4'h6,
    I2cWr = 4'h8, I2cWait = 4'hA, I2cRpt = 4'hC, I2cCfg = 4'hE
  } i2c_cmd_e;

  // What becomes of the DUT when another controller sends a START at the same time
  typedef enum {ArbWon, ArbLostInAddress, ArbLostInData} i2c_arbitration_e;

  // AU_CFG.MODE of the Filter: what it calculates from operands A and B, and registers 0 and 1
  typedef enum logic [3:0] {
    FiltAxB = 4'd0, FiltAxBplusReg0 = 4'd1, FiltAccAxB = 4'd2, FiltAxA = 4'd3,
    FiltAxAplusB = 4'd4, FiltAxAminusB = 4'd5, FiltAccAxA = 4'd6, FiltAxAplusReg0 = 4'd7,
    FiltAxReg1 = 4'd8, FiltAxReg1plusB = 4'd9, FiltAxReg1minusB = 4'd10,
    FiltAxReg1plusReg0 = 4'd11, FiltAccAxReg1 = 4'd12, FiltAplusB = 4'd13, FiltAminusB = 4'd14,
    FiltAplusReg0 = 4'd15
  } filter_mode_e;

  // AU_CFG of the Filter
  typedef struct packed {
    logic [10:0]  unused_31_21;
    logic [4:0]   shift;
    logic [3:0]   unused_15_12;
    filter_mode_e mode;
    logic [5:0]   unused_7_2;
    logic         bypass;
    logic         use_signed;
  } filter_au_cfg_t;

  // FILT: where the operands come from, and whether the results go through the threshold unit.
  // The values not listed are not tested, or use streams, which the SoC does not have.
  localparam logic [31:0] FilterTwoBuffers = 32'd0;
  localparam logic [31:0] FilterOneBuffer = 32'd2;
  localparam logic [31:0] FilterTwoBuffersCount = 32'd4;  // no results in L2
  localparam logic [31:0] FilterOneBufferCount = 32'd6;
  localparam logic [31:0] FilterTwoBuffersThreshold = 32'd8;
  localparam logic [31:0] FilterOneBufferThreshold = 32'd10;

  // The threshold unit replaces each result by 1 if it is above the threshold, or else by 0.
  // It can also count the ones, and raise the ACT event when there are count_goal of them.
  // With count_only, the ones and zeros are not written to L2.
  typedef struct packed {
    logic        used;
    logic        count_only;
    logic [31:0] threshold;
    logic [1:0]  datasize;    // compare the low 1, 2 or 4 bytes of each result
    logic        count_en;
    logic [19:0] count_goal;  // not 0
  } filter_threshold_t;

  // CFG.MODE of an operand of the Filter: the order in which it is read from L2
  typedef enum logic [1:0] {
    FilterLinear = 2'd0, FilterSliding = 2'd1, FilterCircular = 2'd2, Filter2D = 2'd3
  } filter_address_e;

  // The Filter reads its operands in count windows of length elements. A sliding window starts one
  // element after the previous one, and a circular window reads the same elements again. A linear
  // operand is a single window. The modes that accumulate give one result for each window.
  typedef struct packed {
    filter_address_e address_a;
    filter_address_e address_b;  // linear only if address_a is linear too
    logic [15:0]     length;
    logic [15:0]     count;
  } filter_windows_t;

  function automatic bit filter_accumulates(filter_mode_e mode);
    return mode inside {FiltAccAxB, FiltAccAxA, FiltAccAxReg1};
  endfunction

  function automatic bit filter_uses_b(filter_mode_e mode);
    return !(mode inside {FiltAxA, FiltAccAxA, FiltAxAplusReg0, FiltAxReg1, FiltAxReg1plusReg0,
                          FiltAccAxReg1, FiltAplusReg0});
  endfunction

  // The value of FILT for an operation on operands from L2
  function automatic logic [31:0] filter_connection(filter_mode_e mode, filter_threshold_t th);
    bit two;
    two = filter_uses_b(mode);
    if (!th.used) return two ? FilterTwoBuffers : FilterOneBuffer;
    if (th.count_only) return two ? FilterTwoBuffersCount : FilterOneBufferCount;
    return two ? FilterTwoBuffersThreshold : FilterOneBufferThreshold;
  endfunction

  // An operand as the Filter calculates with it: 1 << datasize bytes, extended to 32 bits
  function automatic logic [31:0] filter_operand(logic [31:0] data, int unsigned datasize,
                                                 bit use_signed);
    case (datasize)
      0:       return {{24{data[7] & use_signed}}, data[7:0]};
      1:       return {{16{data[15] & use_signed}}, data[15:0]};
      default: return data;
    endcase
  endfunction

  // The result before the shift. The modes that accumulate add these up over a window.
  function automatic logic [31:0] filter_result(filter_mode_e mode, logic [31:0] a, logic [31:0] b,
                                                logic [31:0] reg0, logic [31:0] reg1);
    case (mode)
      FiltAxB, FiltAccAxB: return a * b;
      FiltAxBplusReg0:    return a * b + reg0;
      FiltAxA, FiltAccAxA: return a * a;
      FiltAxAplusB:       return a * a + b;
      FiltAxAminusB:      return a * a - b;
      FiltAxAplusReg0:    return a * a + reg0;
      FiltAxReg1, FiltAccAxReg1: return a * reg1;
      FiltAxReg1plusB:    return a * reg1 + b;
      FiltAxReg1minusB:   return a * reg1 - b;
      FiltAxReg1plusReg0: return a * reg1 + reg0;
      FiltAplusB:         return a + b;
      FiltAminusB:        return a - b;
      FiltAplusReg0:      return a + reg0;
      default:            return '0;
    endcase
  endfunction

  // SHIFT moves a result right, and fills it with copies of the sign, or zeros if it is unsigned.
  function automatic logic [31:0] filter_shift(logic [31:0] result, filter_au_cfg_t au);
    if (au.use_signed) return 32'($signed(result) >>> au.shift);
    return result >> au.shift;
  endfunction

  // Whether the threshold unit sees a shifted result as above the threshold
  function automatic bit filter_above(logic [31:0] result, filter_threshold_t th, bit use_signed);
    logic [31:0] value;
    value = filter_operand(result, 32'(th.datasize), use_signed);
    if (use_signed) return $signed(value) > $signed(th.threshold);
    return value > th.threshold;
  endfunction

  // --------------------------------------------------------------------------------------------
  // Reporting
  // --------------------------------------------------------------------------------------------
  int unsigned error_count = 0;
  int unsigned check_count = 0;
  event        error_reported;  // udma_env ends the simulation after too many of these

  string       known_issue_text [string];   // the known-issues list
  int unsigned known_issue_hits [string];   // mismatches seen
  int unsigned known_issue_clean [string];  // checks that unexpectedly passed

  // Every error must be reported here, in the bus models too, so that it counts.
  function automatic void tb_error(string msg);
    error_count++;
    $display("[%0t] ERROR: %s", $realtime, msg);
    ->error_reported;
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
  `include "udma_coverage.svh"
  `include "udma_scoreboard.svh"
  `include "udma_env.svh"

endpackage
