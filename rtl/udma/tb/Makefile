# Copyright 2026 Eclipse Foundation
#
# This repository and the accompanying materials are made available under
# the terms of the Solderpad-2.1 License which accompanies this
# distribution, and is available at https://solderpad.org/licenses/SHL-2.1/
#
# AI Disclosure: This file was largely AI-generated. The AI-generated
# portions are made available under CC0-1.0 and not subject to the
# repository's license. The human contributor has reviewed and verified
# that the content is correct.
#
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1 AND CC0-1.0
# Assisted-by: Anthropic Claude Opus 5.5
#
# Build and run the uDMA subsystem testbench with Verilator. "make help" lists the targets.

REPO_ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/../../..)
TB_DIR    := $(REPO_ROOT)/rtl/udma/tb
TEST_DIR  := $(REPO_ROOT)/rtl/udma/tests
BUILD     := $(TB_DIR)/build

VERILATOR ?= verilator
TEST      ?= csr_test
SEED      ?= 1
FAULT     ?= none
WAVES     ?= 0
JOBS      ?= $(shell nproc)

TESTS    := csr_test uart_test qspi_test i2c_test concurrent_test
CI_SEEDS ?= 1 2 3

# Each fault is paired with a test that must catch it.
FAULTS := apb_rdata:csr_test event_extra:csr_test \
          l2_rdata:uart_test l2_wdata:uart_test event_drop:uart_test uart_rx:uart_test \
          l2_rdata:qspi_test l2_wdata:qspi_test flash_io:qspi_test event_drop:qspi_test \
          l2_rdata:i2c_test l2_wdata:i2c_test i2c_read:i2c_test event_drop:i2c_test

VFLAGS := --binary --timing --no-sched-zero-delay --assert --timescale 1ns/1ps \
          --top-module udma_tb_top --x-initial unique --x-assign unique -j $(JOBS) -O3
ifeq ($(WAVES),1)
OBJ    := $(BUILD)/obj_waves
VFLAGS += --trace-fst --trace-structs
else
OBJ    := $(BUILD)/obj
endif

SIM  := $(OBJ)/udma_sim
SRCS := $(wildcard $(TB_DIR)/*.sv $(TB_DIR)/*.svh $(TB_DIR)/*.f $(TB_DIR)/*.vlt) \
        $(wildcard $(TEST_DIR)/*.sv $(TEST_DIR)/*.svh) \
        $(wildcard $(REPO_ROOT)/tb/qspi_model/*.sv) \
        $(shell find $(REPO_ROOT)/rtl/udma/udma_* $(REPO_ROOT)/rtl/core-v-mcu/udma_subsystem \
                     $(REPO_ROOT)/rtl/includes -name '*.sv' -o -name '*.svh' -o -name '*.v')

# Every run needs a fresh result, so the per-run rules depend on this empty target.
.PHONY: help build test ci faults clean FORCE
FORCE:

# One result file per run. Make can build them in parallel; see the ci and faults recipes.
CI_RESULTS    := $(foreach t,$(TESTS),$(foreach s,$(CI_SEEDS),$(BUILD)/$(t).$(s).result))
FAULT_RESULTS := $(foreach f,$(FAULTS),$(BUILD)/fault.$(subst :,.,$(f)).result)

# $(call run_sim,<test>,<seed>,<fault>,<log>,<extra plusargs>) runs the simulator and sets the
# shell variable "status" to 0 if the run passed: a clean exit, TEST_PASS, and no TEST_FAIL.
define run_sim
$(SIM) +TEST=$(1) +FAULT=$(3) +verilator+seed+$(2) +verilator+rand+reset+2 $(5) > $(4) 2>&1; \
status=$$?; \
if [ $$status -eq 0 ] && grep -q '^TEST_PASS' $(4) && ! grep -q '^TEST_FAIL' $(4); \
then status=0; else status=1; fi
endef

help:
	@echo "make build                        compile the testbench"
	@echo "make test TEST=<name> [SEED=<n>]  run one test; WAVES=1 writes build/<name>.<n>.fst"
	@echo "make ci                           run every test with seeds $(CI_SEEDS)"
	@echo "make faults                       check that injected faults are caught"
	@echo "make clean                        remove the build directory"
	@echo "Add -j<n> to ci or faults to run <n> simulations at once."
	@echo "Tests: $(TESTS)"

build: $(SIM)

# "+" lets the make that Verilator runs share this make's -j job slots.
# Verilator leaves the binary untouched if nothing changed, so touch it to mark it up to date.
$(SIM): $(SRCS) $(TB_DIR)/Makefile
	@mkdir -p $(OBJ)
	+cd $(REPO_ROOT) && $(VERILATOR) $(VFLAGS) -Mdir $(OBJ) -o udma_sim -f rtl/udma/tb/udma_tb.f
	@touch $@

# $(filter 1,$(WAVES)) is empty unless WAVES=1, so $(if ...) adds +WAVES only then.
test: $(SIM)
	@$(call run_sim,$(TEST),$(SEED),$(FAULT),$(BUILD)/$(TEST).$(SEED).log,\
	  $(if $(filter 1,$(WAVES)),+WAVES=$(BUILD)/$(TEST).$(SEED).fst)); \
	cat $(BUILD)/$(TEST).$(SEED).log; \
	exit $$status

# Static pattern rule: the stem $* is "<test>.<seed>", split by $(basename) and $(suffix).
# The recipe never fails, so every run completes and the ci recipe can report them all.
$(CI_RESULTS): $(BUILD)/%.result: $(SIM) FORCE
	@$(call run_sim,$(basename $*),$(subst .,,$(suffix $*)),none,$(BUILD)/$*.log); \
	if [ $$status -eq 0 ]; \
	then printf 'PASS  %-16s seed %s\n' $(basename $*) $(subst .,,$(suffix $*)); \
	else printf 'FAIL  %-16s seed %s  see %s\n' $(basename $*) $(subst .,,$(suffix $*)) \
	       $(BUILD)/$*.log; \
	fi > $@

# Here the stem is "<fault>.<test>". A fault counts as caught only if a checker reported it.
$(FAULT_RESULTS): $(BUILD)/fault.%.result: $(SIM) FORCE
	@$(call run_sim,$(subst .,,$(suffix $*)),1,$(basename $*),$(BUILD)/fault.$*.log); \
	if grep -q '^TEST_FAIL' $(BUILD)/fault.$*.log; \
	then printf 'CAUGHT  %-12s %-10s %s\n' $(basename $*) $(subst .,,$(suffix $*)) \
	       "$$(grep -m1 'ERROR' $(BUILD)/fault.$*.log | cut -c1-110)"; \
	else printf 'MISSED  %-12s %-10s see %s\n' $(basename $*) $(subst .,,$(suffix $*)) \
	       $(BUILD)/fault.$*.log; \
	fi > $@

# $^ is the list of result files; $(CI_RESULTS:.result=.log) is the matching list of logs.
ci: $(CI_RESULTS)
	@cat $^
	@echo
	@echo "Known issues seen (not counted as failures):"
	@grep -h '^KNOWN_ISSUE' $(CI_RESULTS:.result=.log) | sed 's/ ([0-9]* mismatches)//' | sort -u
	@grep -h '^NOTE' $(CI_RESULTS:.result=.log) | sort -u || true
	@echo
	@failed=$$(cat $^ | grep -c '^FAIL'); \
	echo "CI: $$failed failed of $(words $^) runs"; \
	[ $$failed -eq 0 ]

faults: $(FAULT_RESULTS)
	@cat $^
	@missed=$$(cat $^ | grep -c '^MISSED'); \
	echo "Faults missed: $$missed"; \
	[ $$missed -eq 0 ]

clean:
	rm -rf $(TB_DIR)/build
