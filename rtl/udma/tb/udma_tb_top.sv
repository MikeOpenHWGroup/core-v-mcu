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
// Testbench top level: DUT, clocks, reset, link partners and test selection.
//
// Plusargs: +TEST=<name>   test to run
//           +WAVES=<file>  write FST waveforms to <file>, in a build with --trace-fst
//           +TRACE         print register writes and L2 accesses
//           +FAULT=<name>  inject a fault, which the checkers must catch (see set_fault)
//           +MAX_ERRORS=<n>  end the simulation after <n> errors, or never if 0; the default is
//                          max_errors in udma_env, which a test can change

`include "pulp_soc_defines.svh"
`include "pulp_peripheral_defines.svh"

module udma_tb_top #(
  parameter bit Coverage = 1'b0  // the build records code coverage (ci_coverage, regression)
);
  import udma_tb_pkg::*;
  import udma_tests_pkg::*;

  // Unrelated clocks. The periods are randomized before the clocks start.
  realtime sys_period = 10ns;
  realtime periph_period = 13ns;
  logic    sys_clk = 1'b0;
  logic    periph_clk = 1'b0;
  logic    rst_n = 1'b1;

  // The models stay in reset until the reset sequence is over, because the random power-up values
  // can look like bus activity.
  logic    model_rst_n;
  assign   model_rst_n = rst_n & reset_done;
  bit      clocks_on = 1'b0;

  initial begin : sys_clk_gen
    wait (clocks_on);
    forever #(sys_period / 2) sys_clk = ~sys_clk;
  end

  initial begin : periph_clk_gen
    wait (clocks_on);
    forever #(periph_period / 2) periph_clk = ~periph_clk;
  end

  udma_tb_apb_if apb_if   (.clk(sys_clk), .rst_n(model_rst_n));
  udma_l2_if    l2_if    (.clk(sys_clk), .rst_n(model_rst_n));
  udma_event_if event_if (.clk(sys_clk), .rst_n(model_rst_n));

  udma_env env = new();

  // ------------------------------------------------------------------------------------------
  // DUT
  // ------------------------------------------------------------------------------------------
  logic [`N_PERIO-1:0] perio_in;
  logic [`N_PERIO-1:0] perio_out;
  logic [`N_PERIO-1:0] perio_oe;

  udma_subsystem #(
    .L2_ADDR_WIDTH(L2AddrWidth)
  ) i_dut (
    .L2_ro_wen_o          (l2_if.ro_wen),
    .L2_ro_req_o          (l2_if.ro_req),
    .L2_ro_gnt_i          (l2_if.ro_gnt),
    .L2_ro_addr_o         (l2_if.ro_addr),
    .L2_ro_be_o           (l2_if.ro_be),
    .L2_ro_wdata_o        (),
    .L2_ro_rvalid_i       (l2_if.ro_rvalid),
    .L2_ro_rdata_i        (l2_if.ro_rdata),
    .L2_wo_wen_o          (l2_if.wo_wen),
    .L2_wo_req_o          (l2_if.wo_req),
    .L2_wo_gnt_i          (l2_if.wo_gnt),
    .L2_wo_addr_o         (l2_if.wo_addr),
    .L2_wo_wdata_o        (l2_if.wo_wdata),
    .L2_wo_be_o           (l2_if.wo_be),
    .L2_wo_rvalid_i       (l2_if.wo_rvalid),
    .L2_wo_rdata_i        (32'h0),
    .dft_test_mode_i      (1'b0),
    .dft_cg_enable_i      (1'b0),
    .sys_clk_i            (sys_clk),
    .efpga_clk_i          (periph_clk),
    .sys_resetn_i         (rst_n),
    .periph_clk_i         (periph_clk),
    .udma_apb_paddr       (apb_if.paddr),
    .udma_apb_pwdata      (apb_if.pwdata),
    .udma_apb_pwrite      (apb_if.pwrite),
    .udma_apb_psel        (apb_if.psel),
    .udma_apb_penable     (apb_if.penable),
    .udma_apb_prdata      (apb_if.prdata),
    .udma_apb_pready      (apb_if.pready),
    .udma_apb_pslverr     (apb_if.pslverr),
    .events_o             (event_if.dut_events),
    .event_valid_i        (event_if.id_valid),
    .event_data_i         (event_if.id),
    .event_ready_o        (),
    .efpga_data_tx_valid_o(),
    .efpga_data_tx_ready_i(1'b0),
    .efpga_data_tx_o      (),
    .efpga_data_rx_valid_i(1'b0),
    .efpga_data_rx_ready_o(),
    .efpga_data_rx_i      (32'h0),
    .efpga_setup_i        (32'h0),
    .efpga_setup_o        (),
    .perio_in_i           (perio_in),
    .perio_out_o          (perio_out),
    .perio_oe_o           (perio_oe)
  );

  // ------------------------------------------------------------------------------------------
  // Link partners
  // ------------------------------------------------------------------------------------------
  bit fault_uart_rx = 1'b0;
  bit fault_flash = 1'b0;
  bit fault_i2c = 1'b0;

  for (genvar i = 0; i < 2; i++) begin : gen_uart
    localparam int unsigned Tx = `PERIO_UART0_TX + i * `PERIO_UART_NPORTS;
    localparam int unsigned Rx = `PERIO_UART0_RX + i * `PERIO_UART_NPORTS;
    udma_uart_if vif ();
    assign vif.dut_tx   = perio_out[Tx];
    assign perio_in[Rx] = vif.dut_rx;
    assign perio_in[Tx] = 1'b0;
    always_comb vif.fault_rx = fault_uart_rx;
    initial env.uart_vif[i] = vif;

    // The receiver's overflow flag, from inside the DUT: no output tells the testbench which
    // characters were lost when the error interrupt is off.
    logic overflow;
    logic prev_overflow = 1'b0;
    assign overflow = i_dut.i_uart_gen[i].i_uart.u_uart_rx.err_overflow_o;
    always @(posedge periph_clk) begin : count_overflows
      if (reset_done && overflow && !prev_overflow) vif.overflows++;
      prev_overflow <= overflow;
    end
  end

  // Each QSPI port has a flash, on the chip select with the port's own number, and an SPI device
  // on the others.
  for (genvar i = 0; i < 2; i++) begin : gen_qspi
    localparam int unsigned Clk = `PERIO_QSPIM0_CLK + i * `PERIO_QSPIM_NPORTS;
    localparam int unsigned Csn = `PERIO_QSPIM0_CSN0 + i * `PERIO_QSPIM_NPORTS;
    localparam int unsigned Io = `PERIO_QSPIM0_DATA0 + i * `PERIO_QSPIM_NPORTS;
    udma_flash_if vif ();
    wire [3:0] io;
    udma_spi_if spi_vif (
      .rst_n   (model_rst_n),
      .sclk    (perio_out[Clk]),
      .cs_n    (perio_out[Csn +: 4]),
      .io      (io),
      .flash_cs(2'(i))
    );
    for (genvar k = 0; k < 4; k++) begin : gen_io
      pullup (io[k]);
      assign io[k]           = perio_oe[Io+k] ? perio_out[Io+k] : 1'bz;
      assign io[k]           = spi_vif.drive_en[k] ? spi_vif.drive[k] : 1'bz;
      assign perio_in[Io+k]  = io[k] ^ (k == 1 && vif.fault_io);
      assign perio_in[Csn+k] = 1'b0;
    end
    assign perio_in[Clk] = 1'b0;
    always_comb vif.fault_io = fault_flash;

    serial_NOR_flash #(
      .TClqv(2ns),
      .TWrsr(2us),
      .TPp  (5us),
      .TSe  (10us)
    ) i_flash (
      .sclk(perio_out[Clk]),
      .si  (io[0]),
      .cs  (perio_out[Csn+i]),
      .wp  (io[2]),
      .hold(io[3]),
      .so  (io[1])
    );
    assign vif.peek_data = i_flash.mem[vif.peek_addr];
    initial env.flash_vif[i] = vif;

    initial env.spi_vif[i] = spi_vif;
  end

  for (genvar i = 0; i < 2; i++) begin : gen_i2c
    localparam int unsigned Scl = `PERIO_I2CM0_SCL + i * `PERIO_I2CM_NPORTS;
    localparam int unsigned Sda = `PERIO_I2CM0_SDA + i * `PERIO_I2CM_NPORTS;
    udma_i2c_if vif (.clk(sys_clk), .rst_n(model_rst_n));
    assign vif.dut_scl_o  = perio_out[Scl];
    assign vif.dut_scl_oe = perio_oe[Scl];
    assign vif.dut_sda_o  = perio_out[Sda];
    assign vif.dut_sda_oe = perio_oe[Sda];
    assign perio_in[Scl]  = vif.scl;
    assign perio_in[Sda]  = vif.sda;
    always_comb vif.fault_read = fault_i2c;
    initial env.i2c_vif[i] = vif;
  end

  // SDIO and Camera have no link partner: idle SDIO bus, static Camera pins.
  assign perio_in[`PERIO_SDIO0_CLK +: `PERIO_SDIO_NPORTS] = '1;
  assign perio_in[`PERIO_CAM0_CLK +: `PERIO_CAM_NPORTS]   = '0;

  // ------------------------------------------------------------------------------------------
  // Fault injection
  // ------------------------------------------------------------------------------------------
  task automatic set_fault(string name);
    case (name)
      "none":       ;
      "apb_rdata":  apb_if.fault_rdata = 1'b1;
      "l2_rdata":   l2_if.fault_rdata = 1'b1;
      "l2_wdata":   l2_if.fault_wdata = 1'b1;
      "event_drop": event_if.fault_drop = 1'b1;
      "event_extra": begin
        @(posedge sys_clk);
        #1ns event_if.fault_extra = 1'b1;
        @(posedge sys_clk);
        #1ns event_if.fault_extra = 1'b0;
      end
      "uart_rx":    fault_uart_rx = 1'b1;
      "flash_io":   fault_flash = 1'b1;
      "i2c_read":   fault_i2c = 1'b1;
      default:      tb_error({"unknown fault: ", name});
    endcase
  endtask

  // ------------------------------------------------------------------------------------------
  // Test control
  // ------------------------------------------------------------------------------------------
  // In simulation a flop is reset by the falling edge of reset or by a clock edge, and starts with
  // a random value. Most peripheral clocks are gated off here, so those flops need the falling
  // edge. Some resets are derived from other flops (REG_RST, then the UART's RX_CLEAN_FIFO), and
  // only get an edge once those flops have been reset. Hence one pulse per level, plus one spare.
  event clear_coverage;

  task automatic apply_reset();
    #20ns;
    clocks_on = 1'b1;
    repeat (3) begin
      rst_n = 1'b0;
      #200ns rst_n = 1'b1;
      #1ns;
    end
    ->clear_coverage;
    #1ns rst_n = 1'b0;
    #200ns;
    @(posedge sys_clk);
    #1ns rst_n = 1'b1;
    reset_done = 1'b1;
  endtask

  // Until the pulses above are over, the random power-up values run code that no test asked for.
  // Forget that, but let the last reset count. Verilator has no $coverage_control.
  if (Coverage) begin : gen_clear_coverage
    always @(clear_coverage) $c("VerilatedCov::zero();");
  end

  initial begin : main
    string         test_name, fault_name;
    udma_test_base test;

    if (!$value$plusargs("TEST=%s", test_name)) test_name = "csr_test";
    if (!$value$plusargs("FAULT=%s", fault_name)) fault_name = "none";
    sys_period    = $urandom_range(12000, 8000) * 1ps;
    periph_period = $urandom_range(25000, 9000) * 1ps;
    // These tests use 50 MHz and 5 MHz, within 0.5%, as software does. The small spread makes the
    // clocks drift against each other. The other tests share faster clocks with the QSPI.
    if (test_name inside {"uart_test", "uart_baud_test", "i2c_bus_test"}) begin
      sys_period    = $urandom_range(20100, 19900) * 1ps;
      periph_period = $urandom_range(201000, 199000) * 1ps;
    end
    // Just under 8 MHz, so that 400 kHz needs the smallest divider that the manual allows
    if (test_name == "i2c_bus_test") begin
      periph_period = $urandom_range(126400, 125200) * 1ps;
    end
    env.test_name = test_name;
    fork
      env.watch_limits();
    join_none
    init_known_issues();
    tb_info($sformatf("test %s, fault %s, sys clock %0.3f ns, periph clock %0.3f ns", test_name,
                      fault_name, sys_period / 1ns, periph_period / 1ns));

    env.apb_vif          = apb_if;
    env.l2_vif           = l2_if;
    env.event_vif        = event_if;
    env.sb.sys_period    = sys_period;
    env.sb.periph_period = periph_period;
    if ($test$plusargs("TRACE")) env.sb.trace = 1'b1;
    for (int a = 0; a < L2Bytes; a++) l2_if.mem.data[a] = 8'($urandom);

    test = create_test(test_name);
    if (test == null) begin
      tb_error({"unknown test: ", test_name});
    end else begin
      test.env  = env;
      apply_reset();
      repeat (10) @(posedge sys_clk);
      env.connect_scoreboard();
      fork
        env.sb.run();
      join_none
      set_fault(fault_name);
      test.run();
      env.sb.final_checks();
      tb_info($sformatf("L2 allocator restarts: %0d, highest address 0x%05h of 0x%05h",
                        env.alloc_wraps, env.alloc_high, env.TopRegion));
    end
    env.terminate("the test has finished");
  end

  initial begin : waves
    string dump_file_name;
    if ($value$plusargs("WAVES=%s", dump_file_name)) begin
      $display("Waves dumped to %s", dump_file_name);
      $dumpfile(dump_file_name);
      $dumpvars(0, udma_tb_top);
    end
    else begin
      $display("Waves not dumped.");
    end
  end

endmodule
