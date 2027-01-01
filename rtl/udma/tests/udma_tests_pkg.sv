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
// All tests, and the factory that creates one by name.

package udma_tests_pkg;
  import udma_tb_pkg::*;

  virtual class udma_test_base;
    udma_env env;
    pure virtual task run();
  endclass

  `include "csr_test.svh"
  `include "uart_test.svh"
  `include "uart_baud_test.svh"
  `include "qspi_test.svh"
  `include "qspi_cmd_test.svh"
  `include "i2c_test.svh"
  `include "i2c_bus_test.svh"
  `include "core_test.svh"
  `include "filter_test.svh"
  `include "concurrent_test.svh"
  `include "random_test.svh"

  function automatic udma_test_base create_test(string name);
    csr_test        csr;
    uart_test       uart;
    uart_baud_test  uart_baud;
    qspi_test       qspi;
    qspi_cmd_test   qspi_cmd;
    i2c_test        i2c;
    i2c_bus_test    i2c_bus;
    core_test       core;
    filter_test     filt;
    concurrent_test concurrent;
    random_test     random;
    case (name)
      "csr_test": begin
        csr = new();
        return csr;
      end
      "uart_test": begin
        uart = new();
        return uart;
      end
      "uart_baud_test": begin
        uart_baud = new();
        return uart_baud;
      end
      "qspi_test": begin
        qspi = new();
        return qspi;
      end
      "qspi_cmd_test": begin
        qspi_cmd = new();
        return qspi_cmd;
      end
      "i2c_test": begin
        i2c = new();
        return i2c;
      end
      "i2c_bus_test": begin
        i2c_bus = new();
        return i2c_bus;
      end
      "core_test": begin
        core = new();
        return core;
      end
      "filter_test": begin
        filt = new();
        return filt;
      end
      "concurrent_test": begin
        concurrent = new();
        return concurrent;
      end
      "random_test": begin
        random = new();
        return random;
      end
      default: return null;
    endcase
  endfunction
endpackage
