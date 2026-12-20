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
// Source list for udma_subsystem and its testbench. Paths are relative to the repository root.

-Irtl/includes
-Irtl/udma/tb
-Irtl/udma/tests

-y rtl/udma/udma_core/rtl/core
-y rtl/udma/udma_core/rtl/common
-y rtl/udma/udma_uart/rtl
-y rtl/udma/udma_qspi/rtl
-y rtl/udma/udma_i2c/rtl
-y rtl/udma/udma_sdio/rtl
-y rtl/udma/udma_camera/rtl
-y rtl/udma/udma_filter/rtl
-y rtl/logint_dc_fifo_xbar
-y rtl/vendor/pulp_platform_common_cells/src
-y rtl/vendor/pulp_platform_common_cells/src/deprecated

rtl/udma/tb/udma_tb.vlt

rtl/vendor/pulp_platform_tech_cells_generic/src/rtl/tc_clk.sv
rtl/vendor/pulp_platform_tech_cells_generic/src/deprecated/pulp_clk_cells.sv
rtl/vendor/pulp_platform_tech_cells_generic/src/deprecated/pulp_clock_gating_async.sv
rtl/core-v-mcu/udma_subsystem/udma_subsystem.sv

tb/qspi_model/serial_NOR_flash.sv

rtl/udma/tb/udma_types_pkg.sv
rtl/udma/tb/udma_tb_apb_if.sv
rtl/udma/tb/udma_l2_if.sv
rtl/udma/tb/udma_uart_if.sv
rtl/udma/tb/udma_i2c_if.sv
rtl/udma/tb/udma_spi_if.sv
rtl/udma/tb/udma_misc_ifs.sv
rtl/udma/tb/udma_tb_pkg.sv
rtl/udma/tb/udma_checks.sv
rtl/udma/tests/udma_tests_pkg.sv
rtl/udma/tb/udma_tb_top.sv
