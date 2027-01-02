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
// every data size, and random lengths, alignments and L2 speeds. Then the threshold unit, with
// one and two operands. The scoreboard checks the results and the events.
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
    for (int unsigned size = 0; size < 3; size++) begin
      for (int s = 0; s < 2; s++) begin
        for (int count_en = 0; count_en < 2; count_en++) begin
          repeat (4) begin
            threshold(1'b0, size, s[0], count_en[0]);
            threshold(1'b1, size, s[0], count_en[0]);
          end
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
    logic [31:0]    reg0, reg1;
    int unsigned    size_b, count;
    au            = '0;
    au.mode       = mode;
    au.use_signed = use_signed;
    au.shift      = 5'(shift);
    reg0          = $urandom;
    reg1          = $urandom;
    size_b        = $urandom_range(2);
    count         = ($urandom_range(4) == 0) ? 1 : $urandom_range(40, 2);
    repeat (count) begin
      a.push_back($urandom);
      b.push_back($urandom);
    end
    env.l2_vif.grant_percent = $urandom_range(100, 20);
    if (env.sb.trace) tb_info($sformatf("Filter %s, signed %0d, shift %0d", mode.name(),
                                        use_signed, shift));
    env.filter_run(au, reg0, reg1, a, size, b, size_b, $urandom_range(2));
    check_status();
  endtask

  // One operation on random data that goes through the threshold unit, which compares 1 << size
  // bytes of each result. The threshold is one of the results, so there is always one that equals
  // it, and usually some above it.
  task threshold(bit two_operands, int unsigned size, bit use_signed, bit count_en);
    filter_au_cfg_t    au;
    filter_threshold_t th;
    word_q_t           a, b;
    logic [31:0]       reg0, reg1, result, got;
    int unsigned       size_a, size_b, pick;
    au            = '0;
    do au.mode = filter_mode_e'($urandom_range(15));
    while (filter_uses_b(au.mode) != two_operands || filter_accumulates(au.mode));
    au.use_signed = use_signed;
    au.shift      = 5'($urandom_range(8));
    reg0          = $urandom;
    reg1          = $urandom;
    size_a        = $urandom_range(2);
    size_b        = $urandom_range(2);
    repeat ($urandom_range(40, 2)) begin
      a.push_back($urandom);
      b.push_back($urandom);
    end
    pick          = $urandom_range(a.size() - 1);
    result        = filter_shift(filter_result(au.mode, filter_operand(a[pick], size_a, use_signed),
                                               filter_operand(b[pick], size_b, use_signed),
                                               reg0, reg1), au);
    th.used       = 1'b1;
    th.datasize   = 2'(size);
    th.threshold  = filter_operand(result, size, use_signed);
    th.count_en   = count_en;
    // Half the time the count that the last operation left in BINCU_VAL, which must not raise the
    // ACT event at the start.
    if (env.sb.filter_ones != 0 && $urandom_range(1) == 1) th.count_goal = 20'(env.sb.filter_ones);
    else th.count_goal = 20'($urandom_range(a.size(), 1));
    // Slow enough at times for the results to wait for L2: each must still be counted only once.
    env.l2_vif.grant_percent = $urandom_range(100, 20);
    if (env.sb.trace) tb_info($sformatf("Filter %s, signed %0d, threshold 0x%08h, size %0d",
                                        au.mode.name(), use_signed, th.threshold, size));
    env.filter_run(au, reg0, reg1, a, size_a, b, size_b, $urandom_range(2), th);
    check_status();
    env.read_reg(IdFilter + 1, FilterBincuVal, got);
    check_eq("Filter BINCU_VAL after an operation", got, env.sb.filter_ones);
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
