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
// The uDMA Filter, from L2 to L2: every mode that does not accumulate, signed and unsigned, with
// every data size, and random lengths, alignments and L2 speeds. The scoreboard checks the results.
// Included by udma_tests_pkg.

class filter_test extends udma_test_base;
  localparam filter_mode_e Modes [13] = '{
    FiltAxB, FiltAxBplusReg0, FiltAxA, FiltAxAplusB, FiltAxAminusB, FiltAxAplusReg0, FiltAxReg1,
    FiltAxReg1plusB, FiltAxReg1minusB, FiltAxReg1plusReg0, FiltAplusB, FiltAminusB, FiltAplusReg0
  };

  task run();
    env.enable_clocks();
    adc_to_millivolts(40);
    adc_to_millivolts(-25);
    foreach (Modes[m]) begin
      for (int unsigned size = 0; size < 3; size++) begin
        for (int s = 0; s < 2; s++) begin
          operation(Modes[m], s[0], size, 0);
          operation(Modes[m], s[0], size, $urandom_range(31, 1));
        end
      end
    end
    env.wait_idle(20000);
  endtask

  // What software would use the Filter for: turn 256 readings of a 12-bit ADC with a 3.3 V
  // reference into millivolts, with an offset.
  task adc_to_millivolts(int offset);
    filter_au_cfg_t au;
    word_q_t        raw, none;
    au            = '0;
    au.mode       = FiltAxReg1plusReg0;
    au.use_signed = 1'b1;
    au.shift      = 5'd12;
    repeat (256) raw.push_back($urandom_range(4095));
    env.filter_run(au, 32'(offset * 4096), 32'd3300, raw, 1, none, 0, 1);
    check_status();
  endtask

  // One operation on random data. size is the data size of operand A; the others are random.
  task operation(filter_mode_e mode, bit use_signed, int unsigned size, int unsigned shift);
    filter_au_cfg_t au;
    word_q_t        a, b;
    logic [31:0]    reg0, reg1, next_a, next_b, result;
    int unsigned    size_b, count;
    au            = '0;
    au.mode       = mode;
    au.use_signed = use_signed;
    au.shift      = 5'(shift);
    reg0          = $urandom;
    reg1          = $urandom;
    size_b        = $urandom_range(2);
    count         = ($urandom_range(4) == 0) ? 1 : $urandom_range(40, 2);
    // Whether the shift of an unsigned result may copy bit 31 is not decided, so keep that bit 0.
    if (!use_signed && shift != 0) reg0[31] = 1'b0;
    repeat (count) begin
      do begin
        next_a = $urandom;
        next_b = $urandom;
        result = filter_result(mode, filter_operand(next_a, size, use_signed),
                               filter_operand(next_b, size_b, use_signed), reg0, reg1);
      end while (!use_signed && shift != 0 && result[31]);
      a.push_back(next_a);
      b.push_back(next_b);
    end
    env.l2_vif.grant_percent = $urandom_range(100, 20);
    if (env.sb.trace) tb_info($sformatf("Filter %s, signed %0d, shift %0d", mode.name(),
                                        use_signed, shift));
    env.filter_run(au, reg0, reg1, a, size, b, size_b, $urandom_range(2));
    check_status();
  endtask

  // STATUS bit 0 is set at the end of an operation, and writing 1 clears it.
  task check_status();
    logic [31:0] got;
    env.read_reg(IdFilter + 1, FilterStatus, got);
    check_eq("Filter STATUS after an operation", got, 32'h1);
    env.write_reg(IdFilter + 1, FilterStatus, 32'h1);
    env.read_reg(IdFilter + 1, FilterStatus, got);
    check_eq("Filter STATUS after writing 1", got, 32'h0);
  endtask
endclass
