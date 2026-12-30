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
// All six in-scope peripherals at once, each running random transfers, while the L2 grant rate
// changes at random. Included by udma_tests_pkg.
//
// The settings come from randomize(), which needs a constraint solver (z3) at run time. The
// constraints favor the edges of each range: the shortest transfers, divider and length values
// at the boundaries of the register fields, and the extremes of the grant rate. They also keep
// slow settings short, so that a run stays within its time budget.

// One UART transfer in both directions at once
class random_uart_cfg;
  rand int unsigned baud;
  rand int unsigned bits;
  rand bit          parity;
  rand bit          two_stop;
  rand int unsigned length;
  rand int unsigned misalign;
  rand bit          continuous;  // four buffers in continuous mode, and no length or misalign

  constraint c_continuous {
    continuous dist {0 := 7, 1 := 1};
    continuous -> baud == 115200;
  }
  constraint c_format {
    bits inside {[5:8]};
    misalign inside {[0:3]};
  }
  constraint c_baud {
    baud dist {115200 := 4, 57600 := 2, 38400 := 2, 19200 := 1};
  }
  constraint c_length {
    length dist {1 := 2, [2:7] :/ 2, [8:63] :/ 4, [64:200] :/ 1};
    (baud < 115200) -> length <= 16;
  }

  function string convert2string();
    string s;
    s = $sformatf("%0d baud, %0d bits, parity %0d, %0d stop, ", baud, bits, parity,
                  two_stop ? 2 : 1);
    if (continuous) return {s, "continuous mode"};
    return {s, $sformatf("%0d bytes, misalign %0d", length, misalign)};
  endfunction
endclass

// One QSPI operation with the flash
class random_qspi_cfg;
  typedef enum {ProgramRead, Read, EraseRead} op_e;

  rand op_e          op;
  rand int unsigned  clkdiv;  // SPI_CMD_CFG.CLKDIV
  rand bit           mode3;   // SPI mode 3, or mode 0
  rand bit           quad;
  rand qspi_layout_e layout;
  rand int unsigned  length;
  rand int unsigned  misalign;
  rand bit [23:0]    addr;

  constraint c_op {
    op dist {ProgramRead := 4, Read := 2, EraseRead := 1};
  }
  // The flash drives read data 7 ns after the clock falls, so a divider below 2 could be too fast
  // for it, which would not be a bug in the RTL.
  constraint c_clkdiv {
    clkdiv dist {2 := 3, [3:7] :/ 4, [8:31] :/ 2, [32:255] :/ 1};
  }
  // 256 is a whole flash page.
  constraint c_length {
    length dist {1 := 2, [2:15] :/ 2, [16:127] :/ 3, [128:255] :/ 1, 256 := 1};
    (layout == QspiPacked) -> (length % 4 == 0);
    (clkdiv > 7) -> length <= 64;
    (clkdiv > 31) -> length <= 8;
  }
  constraint c_misalign { misalign inside {[0:3]}; }

  function string convert2string();
    return $sformatf("%s at 0x%06h, clkdiv %0d, mode %0d, %s, %s, %0d bytes, misalign %0d",
                     op.name(), addr, clkdiv, mode3 ? 3 : 0, quad ? "quad" : "single",
                     layout.name(), length, misalign);
  endfunction
endclass

// One frame with the SPI device, which has every SPI mode, word size and bit order,
// or a repeat loop
class random_spi_cfg;
  rand bit          loop;
  rand spi_cmd_e    op;         // for a frame
  rand int unsigned clkdiv;
  rand int unsigned mode;
  rand int unsigned cs_offset;  // from the flash's chip select
  rand bit          quad;
  rand bit          lsb_first;
  rand int unsigned bits;
  rand int unsigned per_beat;   // words in each L2 access
  rand int unsigned beats;
  rand int unsigned shorter;    // bytes that the last L2 access is short of a full one
  rand int unsigned commands;   // for a loop
  rand int unsigned repeats;
  rand int unsigned cmd_misalign;

  constraint c_loop { loop dist {0 := 3, 1 := 1}; }
  constraint c_op {
    op inside {SpiTxData, SpiRxData, SpiFullDupl};
    (op == SpiFullDupl) -> !quad;  // the RTL has no quad full duplex
  }
  constraint c_frame {
    mode inside {[0:3]};
    cs_offset inside {[1:3]};
    clkdiv dist {[0:1] :/ 3, [2:7] :/ 4, [8:31] :/ 2, [32:255] :/ 1};
  }
  constraint c_words {
    bits inside {8, 16, 32};
    per_beat inside {1, 2, 4};
    per_beat * bits <= 32;
    beats dist {1 := 2, [2:15] :/ 3, [16:63] :/ 3, [64:100] :/ 1};
    (clkdiv > 7) -> beats <= 16;
    (clkdiv > 31) -> beats <= 2;
  }
  // The QSPI can only send whole words.
  constraint c_shorter {
    shorter < per_beat * bits / 8;
    (op == SpiTxData) -> shorter % (bits / 8) == 0;
    shorter dist {0 := 1, [1:3] :/ 1};
  }
  constraint c_cmd_misalign { cmd_misalign dist {0 := 1, [1:3] :/ 1}; }
  constraint c_repeats {
    commands inside {[1:6]};
    repeats dist {0 := 1, 1 := 2, [2:20] :/ 4};
    (clkdiv > 7) -> repeats <= 5;
    (clkdiv > 31) -> repeats <= 2;
  }

  function string convert2string();
    string s;
    s = $sformatf("SPI device, clkdiv %0d, mode %0d, command misalign %0d, ", clkdiv, mode,
                  cmd_misalign);
    if (loop) return {s, $sformatf("loop of %0d commands, %0d times", commands, repeats)};
    return {s, $sformatf("%s, %s, %s first, %0d x %0d words of %0d bits, %0d bytes short",
                         op.name(), quad ? "quad" : "single", lsb_first ? "LSB" : "MSB", beats,
                         per_beat, bits, shorter)};
  endfunction
endclass

// Four buffers in continuous mode on one channel of a QSPI or an I2C
class random_continuous_cfg;
  typedef enum {Rx, Tx, Cmd} which_e;

  rand bit          enable;  // or no such transfer this time
  rand which_e      channel;
  rand int unsigned beat;    // bytes in each L2 access, for the QSPI data channels

  constraint c_enable { enable dist {0 := 5, 1 := 1}; }
  constraint c_beat { beat inside {1, 2, 4}; }

  function string convert2string();
    return $sformatf("continuous mode, %s channel, %0d bytes in each access", channel.name(), beat);
  endfunction
endclass

// One I2C write followed by a read of the same bytes, or a transfer to a missing target
class random_i2c_cfg;
  rand int unsigned div;  // I2C_CMD_CFG divider
  rand bit [7:0]    ptr;  // the target's register pointer
  rand int unsigned length;
  rand int unsigned misalign;
  rand bit          missing;
  rand bit          ten_bit;  // use the target's 10-bit address
  rand int unsigned stretch;  // how often the target stretches the clock, in percent

  // 255 and 256 are either side of the boundary of an 8-bit divider.
  constraint c_div {
    div dist {16 := 2, [17:63] :/ 4, [64:254] :/ 2, [255:256] :/ 2, [257:300] :/ 1};
  }
  // A write repeats at most 255 times, once for the pointer, so it holds at most 254 data bytes.
  constraint c_length {
    length dist {1 := 2, [2:15] :/ 3, [16:127] :/ 2, [128:253] :/ 1, 254 := 1};
    (div > 63) -> length <= 4;
    missing -> length <= 4;
  }
  constraint c_misalign { misalign inside {[0:3]}; }
  constraint c_missing { missing dist {0 := 9, 1 := 1}; }
  constraint c_stretch { stretch dist {0 := 2, [1:30] :/ 1}; }

  function string convert2string();
    return $sformatf({"%s, %0d-bit address, div %0d, pointer 0x%02h, %0d bytes, misalign %0d, ",
                      "%0d%% stretched"},
                     missing ? "missing target" : "write and read", ten_bit ? 10 : 7, div, ptr,
                     length, misalign, stretch);
  endfunction
endclass

// How often L2 grants a waiting request, and for how long
class random_grant_cfg;
  rand int unsigned percent;
  rand int unsigned cycles;

  constraint c_percent { percent dist {[2:5] :/ 1, [6:30] :/ 2, [31:99] :/ 4, 100 := 2}; }
  // A slow L2 for long can overflow a UART receiver, which loses a character by design. The
  // scoreboard expects such losses; this keeps them rare.
  constraint c_cycles {
    cycles dist {[100:1000] :/ 1, [1001:10000] :/ 3};
    (percent < 6) -> cycles <= 1000;
  }
endclass

class random_test extends udma_test_base;
  // No new operation starts after this much simulated time.
  localparam realtime Budget = 30ms;

  local uart_test     uart;
  local qspi_test     qspi;
  local qspi_cmd_test qspi_cmd;
  local i2c_test      i2c;
  local core_test     core;
  local int           ports_running;

  task run();
    uart     = new();
    qspi     = new();
    qspi_cmd = new();
    i2c      = new();
    core     = new();
    uart.env = env;
    qspi.env = env;
    qspi_cmd.env = env;
    i2c.env  = env;
    core.env = env;
    env.enable_clocks();
    // Quad transfers need the flash's quad enable bit.
    fork
      qspi.set_quad_enable(0, udma_env::qspi_cfg(4, 0));
      qspi.set_quad_enable(1, udma_env::qspi_cfg(4, 0));
    join
    ports_running = 6;
    fork
      uart_port(0);
      uart_port(1);
      qspi_port(0);
      qspi_port(1);
      i2c_port(0);
      i2c_port(1);
      vary_grants();
    join
    env.l2_vif.grant_percent = 70;
    env.wait_idle(20000);
  endtask

  // randomize() returns 0 if it cannot solve the constraints, or if the solver is missing. The
  // settings are then not random, so the test stops.
  function bit randomized(int ok, string what);
    if (ok == 0) tb_error({what, ": randomize() failed; is the z3 solver installed?"});
    return ok != 0;
  endfunction

  task uart_port(int i);
    random_uart_cfg c = new();
    while ($realtime < Budget && randomized(c.randomize(), $sformatf("UART%0d", i))) begin
      tb_info($sformatf("UART%0d: %s", i, c.convert2string()));
      if (c.continuous) begin
        env.uart_setup(i, c.baud, c.bits, c.parity, c.two_stop, 0);
        core.uart_continuous(i);
        uart.drain(i);
      end else begin
        uart.full_duplex(i, c.baud, c.bits, c.parity, c.two_stop, c.length, c.misalign);
      end
    end
    ports_running--;
  endtask

  task qspi_port(int i);
    random_qspi_cfg       c = new();
    random_spi_cfg        d = new();
    random_continuous_cfg r = new();
    logic [31:0]          cfg;
    while ($realtime < Budget && randomized(c.randomize(), $sformatf("QSPI%0d", i))) begin
      tb_info($sformatf("QSPI%0d: %s", i, c.convert2string()));
      cfg = udma_env::qspi_cfg(c.clkdiv, c.mode3 ? 3 : 0);
      case (c.op)
        random_qspi_cfg::ProgramRead: begin
          qspi.program_page(i, cfg, c.addr, c.length, c.layout, c.quad, c.misalign);
          qspi.read_data(i, cfg, c.addr, c.length, c.layout, c.quad, c.misalign);
        end
        random_qspi_cfg::Read: qspi.read_data(i, cfg, c.addr, c.length, c.layout, c.quad,
                                              c.misalign);
        random_qspi_cfg::EraseRead: begin
          qspi.erase_sector(i, cfg, c.addr);
          qspi.read_data(i, cfg, c.addr, c.length, c.layout, c.quad, c.misalign);
        end
        default: tb_error($sformatf("QSPI%0d: no such operation", i));
      endcase
      if (randomized(d.randomize(), $sformatf("QSPI%0d", i))) spi_device(i, d);
      if (randomized(r.randomize(), $sformatf("QSPI%0d", i)) && r.enable) begin
        tb_info($sformatf("QSPI%0d: %s", i, r.convert2string()));
        case (r.channel)
          random_continuous_cfg::Rx: core.qspi_rx(i, r.beat);
          random_continuous_cfg::Tx: core.qspi_tx(i, r.beat);
          default:                   core.qspi_cmd(i);
        endcase
      end
    end
    ports_running--;
  endtask

  task spi_device(int i, random_spi_cfg d);
    logic [31:0] cfg;
    int          cs;
    tb_info($sformatf("QSPI%0d: %s", i, d.convert2string()));
    cfg = udma_env::qspi_cfg(d.clkdiv, d.mode);
    cs  = (i + d.cs_offset) % 4;
    if (d.loop) begin
      qspi_cmd.loop(i, cfg, cs, d.commands, d.repeats, d.cmd_misalign);
    end else begin
      qspi_cmd.transfer(i, cfg, cs, d.op, d.quad, d.lsb_first, d.bits, d.per_beat,
                        d.beats * d.per_beat, d.shorter, d.cmd_misalign);
    end
  endtask

  task i2c_port(int i);
    random_i2c_cfg        c = new();
    random_continuous_cfg r = new();
    while ($realtime < Budget && randomized(c.randomize(), $sformatf("I2C%0d", i))) begin
      tb_info($sformatf("I2C%0d: %s", i, c.convert2string()));
      if (c.missing) begin
        env.i2c_run(i, udma_env::i2c_write_cmds(c.div, i2c_test::Missing, c.ptr,
                                                udma_env::random_bytes(c.length)), 0, c.misalign);
      end else begin
        env.i2c_stretch(i, c.stretch, 12 * (c.div + 1) * env.sb.periph_period);  // three bits
        i2c.write_read(i, c.div, c.ptr, c.length, c.misalign, c.ten_bit);
        env.i2c_stretch(i, 0, 0);
      end
      if (randomized(r.randomize(), $sformatf("I2C%0d", i)) && r.enable) begin
        tb_info($sformatf("I2C%0d: continuous mode, %s channel", i,
                          (r.channel == random_continuous_cfg::Rx) ? "RX" : "TX"));
        if (r.channel == random_continuous_cfg::Rx) core.i2c_rx(i);
        else core.i2c_tx(i);
      end
    end
    ports_running--;
  endtask

  task vary_grants();
    random_grant_cfg c = new();
    while (ports_running != 0 && randomized(c.randomize(), "L2 grants")) begin
      env.l2_vif.grant_percent = c.percent;
      env.wait_cycles(c.cycles);
    end
  endtask
endclass
