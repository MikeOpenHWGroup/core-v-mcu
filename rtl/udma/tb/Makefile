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
# Empty: the test decides.
MAX_ERRORS ?=
BAUD      ?= 115200
FORMAT    ?= 8N1
# Verilator compile threads: half the CPUs, and at least 1.
JOBS      ?= $(shell n=$$(nproc); echo $$(( n > 1 ? n / 2 : 1 )))

TESTS        := csr_test uart_test qspi_test qspi_cmd_test i2c_test i2c_bus_test core_test \
                filter_test concurrent_test
CI_SEEDS     ?= 1 2 3
RANDOM_SEEDS ?= 1 2 3 4 5 6 7 8

# Every ci run as <test>.<seed>: each test with each of CI_SEEDS, then random_test with each of
# RANDOM_SEEDS.
CI_RUNS := $(foreach t,$(TESTS),$(foreach s,$(CI_SEEDS),$(t).$(s))) \
           $(foreach s,$(RANDOM_SEEDS),random_test.$(s))
# The same runs, seed by seed, so that a mutant meets every test early.
MUTANT_RUNS := $(foreach s,$(CI_SEEDS),$(foreach t,$(TESTS),$(t).$(s))) \
               $(foreach s,$(RANDOM_SEEDS),random_test.$(s))

# The runs that only the regression adds: uart_baud_test.<baud>_<format> for every combination of
# baud rate, parity (N or E) and stop bits. The slowest come first, so that -j finishes sooner.
BAUDS     := 300 2400 9600 19200 38400 57600 115200
FORMATS   := 8N1 8N2 8E1 8E2
BAUD_RUNS := $(foreach b,$(BAUDS),$(foreach f,$(FORMATS),uart_baud_test.$(b)_$(f)))

# $(call seed_of,<suffix>) is the seed of a run, and $(call baud_args,<baud>_<format>) gives the
# plusargs of uart_baud_test. A plain seed gives no plusargs.
seed_of   = $(if $(findstring _,$(1)),1,$(1))
baud_args = $(if $(findstring _,$(1)),+BAUD=$(firstword $(subst _, ,$(1))) \
              +PARITY=$(if $(findstring E,$(1)),1,0) \
              +STOP_BITS=$(if $(filter %2,$(1)),2,1))

# randomize() runs a constraint solver: the program named first in VERILATOR_SOLVER, or z3.
SOLVER := $(firstword $(or $(VERILATOR_SOLVER),z3))

# Each fault is paired with a test that must catch it.
FAULTS := apb_rdata:csr_test event_extra:csr_test \
          l2_rdata:uart_test l2_wdata:uart_test event_drop:uart_test uart_rx:uart_test \
          l2_rdata:qspi_test l2_wdata:qspi_test flash_io:qspi_test event_drop:qspi_test \
          l2_rdata:i2c_test l2_wdata:i2c_test i2c_read:i2c_test event_drop:i2c_test \
          l2_rdata:filter_test l2_wdata:filter_test event_drop:filter_test

# Each patch puts one bug into a copy of the RTL.
PATCHES := $(sort $(wildcard $(TB_DIR)/mutants/*.patch))
MUTANTS := $(patsubst $(TB_DIR)/mutants/%.patch,%,$(PATCHES))

# -f never asks questions, and refuses a patch whose bug is already in the RTL.
PATCH := LC_ALL=C patch -f -p1 -F0

VFLAGS := --binary --timing --no-sched-zero-delay --assert --timescale 1ns/1ps \
          --top-module udma_tb_top --x-initial unique --x-assign unique -O3 \
          -Wwarn-UNDRIVEN
ifeq ($(WAVES),1)
OBJ    := $(BUILD)/obj_waves
VFLAGS += --trace-fst --trace-structs
else
OBJ    := $(BUILD)/obj
endif

SIM  := $(OBJ)/udma_sim

# The coverage build. -fno-split keeps the counter of an always_comb block with the block: apart
# from it, the counter runs only once. Counters also cause UNOPTFLAT warnings, which are only about
# speed.
COV       := $(BUILD)/coverage
COV_SIM   := $(COV)/obj/udma_sim
COV_FLAGS := --coverage-line --coverage-branch --coverage-user -GCoverage=1 -fno-split \
             -Wno-UNOPTFLAT

SRCS := $(wildcard $(TB_DIR)/*.sv $(TB_DIR)/*.svh $(TB_DIR)/*.f $(TB_DIR)/*.vlt) \
        $(wildcard $(TEST_DIR)/*.sv $(TEST_DIR)/*.svh) \
        $(wildcard $(REPO_ROOT)/tb/qspi_model/*.sv) \
        $(shell find $(REPO_ROOT)/rtl/udma/udma_* $(REPO_ROOT)/rtl/core-v-mcu/udma_subsystem \
                     $(REPO_ROOT)/rtl/includes $(REPO_ROOT)/rtl/logint_dc_fifo_xbar \
                     $(REPO_ROOT)/rtl/vendor/pulp_platform_common_cells/src \
                     $(REPO_ROOT)/rtl/vendor/pulp_platform_tech_cells_generic \
                     -name '*.sv' -o -name '*.svh' -o -name '*.v')

.PHONY: help build test ci regression faults mutants refresh-mutants ci_coverage clean \
        check-solver FORCE

# An empty target that is never up to date. The rules that depend on it always run, so that old
# results are never reused.
FORCE:

check-solver:
	@command -v $(SOLVER) > /dev/null || { \
	  echo "ERROR: the constraint solver '$(SOLVER)' was not found. random_test needs it for"; \
	  echo "randomize(). Install z3, or set VERILATOR_SOLVER; see README.md."; exit 1; }

# One result file per run. Make can build them in parallel; see the ci and faults recipes.
CI_RESULTS    := $(foreach r,$(CI_RUNS),$(BUILD)/$(r).result)
FAULT_RESULTS := $(foreach f,$(FAULTS),$(BUILD)/fault.$(subst :,.,$(f)).result)
MUTANT_RESULTS := $(foreach m,$(MUTANTS),$(BUILD)/mutants/$(m).result)
COV_RESULTS   := $(foreach r,$(CI_RUNS),$(COV)/$(r).result)
REG_RESULTS   := $(foreach r,$(BAUD_RUNS) $(CI_RUNS),$(COV)/$(r).result)

# Results on the unmodified RTL. Faults always use seed 1, so it is needed whatever CI_SEEDS is.
BASE_RESULTS := $(sort $(CI_RESULTS) $(foreach t,$(TESTS),$(BUILD)/$(t).1.result))

# $(call run_sim,<test>,<seed>,<fault>,<log>,<extra plusargs>,<simulator>) runs a simulation and
# sets the shell variable "status" to 0 if it passed: a clean exit, TEST_PASS, and no TEST_FAIL.
# The last argument defaults to $(SIM).
define run_sim
$(or $(6),$(SIM)) +TEST=$(1) +FAULT=$(3) +verilator+seed+$(2) +verilator+rand+reset+2 $(5) > $(4) 2>&1; \
status=$$?; \
if [ $$status -eq 0 ] && grep -q '^TEST_PASS' $(4) && ! grep -q '^TEST_FAIL' $(4); \
then status=0; else status=1; fi
endef

help:
	@echo "make build                        compile the testbench"
	@echo "make test TEST=<name> [SEED=<n>]  run one test; WAVES=1 writes build/<name>.<n>.fst"
	@echo "make ci                           run every test with seeds $(CI_SEEDS), and"
	@echo "                                  random_test with seeds $(RANDOM_SEEDS)"
	@echo "make regression                   run the ci tests, and the UART with every combination"
	@echo "                                  of baud rate, parity and stop bits, and report the"
	@echo "                                  coverage of them all"
	@echo "make faults                       check that injected faults are caught"
	@echo "make mutants                      check that known bugs, put into the RTL, are caught"
	@echo "make refresh-mutants              update mutant patches whose RTL lines have moved"
	@echo "make ci_coverage                  report how much of the RTL and its features ci uses"
	@echo "make clean                        remove the build directory and the coverage holes report"
	@echo "Add -j<n> to ci, regression, faults, mutants or ci_coverage to run <n> jobs at once."
	@echo "Tests: $(TESTS) random_test uart_baud_test"

build: $(SIM)

# "+" lets the make that Verilator runs share this make's -j job slots.
# Verilator leaves the binary untouched if nothing changed, so touch it to mark it up to date.
# $(@D) is the directory of the simulator being built.
$(COV_SIM): VFLAGS += $(COV_FLAGS)
$(SIM) $(COV_SIM): $(SRCS) $(TB_DIR)/Makefile
	@mkdir -p $(@D)
	+cd $(REPO_ROOT) && $(VERILATOR) $(VFLAGS) -j $(JOBS) -Mdir $(@D) -o udma_sim \
	  -f rtl/udma/tb/udma_tb.f
	@touch $@

# $(filter 1,$(WAVES)) is empty unless WAVES=1, so $(if ...) adds +WAVES only then.
test: $(SIM) | check-solver
	@$(call run_sim,$(TEST),$(SEED),$(FAULT),$(BUILD)/$(TEST).$(SEED).log,\
	  $(call baud_args,$(BAUD)_$(FORMAT)) $(addprefix +MAX_ERRORS=,$(MAX_ERRORS)) \
	  $(if $(filter 1,$(WAVES)),+WAVES=$(BUILD)/$(TEST).$(SEED).fst)); \
	cat $(BUILD)/$(TEST).$(SEED).log; \
	exit $$status

# Static pattern rule: the stem $* is "<test>.<seed>", split by $(basename) and $(suffix).
# The recipe never fails, so every run completes and the ci recipe can report them all.
$(BASE_RESULTS): $(BUILD)/%.result: $(SIM) FORCE | check-solver
	@$(call run_sim,$(basename $*),$(subst .,,$(suffix $*)),none,$(BUILD)/$*.log); \
	if [ $$status -eq 0 ]; \
	then printf 'PASS  %-16s seed %s\n' $(basename $*) $(subst .,,$(suffix $*)); \
	else printf 'FAIL  %-16s seed %s  see %s\n' $(basename $*) $(subst .,,$(suffix $*)) \
	       $(BUILD)/$*.log; \
	fi > $@

# Here the stem is "<fault>.<test>". A fault counts as caught only if a checker reported it, and
# only if the test passes without the fault.
$(FAULT_RESULTS): $(BUILD)/fault.%.result: $(BASE_RESULTS)
	@$(call run_sim,$(subst .,,$(suffix $*)),1,$(basename $*),$(BUILD)/fault.$*.log); \
	if grep -q '^FAIL' $(BUILD)/$(subst .,,$(suffix $*)).1.result; \
	then printf 'INVALID %-12s %-10s the test fails without the fault\n' $(basename $*) \
	       $(subst .,,$(suffix $*)); \
	elif grep -q '^TEST_FAIL' $(BUILD)/fault.$*.log; \
	then printf 'CAUGHT  %-12s %-10s %s\n' $(basename $*) $(subst .,,$(suffix $*)) \
	       "$$(grep -m1 'ERROR' $(BUILD)/fault.$*.log | cut -c1-110)"; \
	else printf 'MISSED  %-12s %-10s see %s\n' $(basename $*) $(subst .,,$(suffix $*)) \
	       $(BUILD)/fault.$*.log; \
	fi > $@

# Build one mutant from patched copies of the files that its patch names. The copies replace the
# originals in the file list, and come first so that Verilator does not search for the originals.
# Then run the ci tests until one fails, leaving out those that fail on the unmodified RTL.
$(MUTANT_RESULTS): $(BUILD)/mutants/%.result: $(TB_DIR)/mutants/%.patch $(BASE_RESULTS)
	@dir=$(BUILD)/mutants/$*; mkdir -p $$dir; cd $(REPO_ROOT) || exit 1; \
	files=$$(sed -n 's|^+++ b/||p' $<); \
	cp --parents $$files $$dir; \
	printf "$$dir/%s\n" $$files > $$dir/mutant.f; \
	printf '%s\n' $$files | grep -vxFf - rtl/udma/tb/udma_tb.f >> $$dir/mutant.f; \
	result=MISSED; info='no test failed'; skipped=0; \
	if ! $(PATCH) -s -d $$dir < $< > $$dir/patch.log 2>&1; \
	then result=STALE; info='the patch does not apply'; \
	elif ! $(VERILATOR) $(VFLAGS) -j 1 -Mdir $$dir/obj -o udma_sim -f $$dir/mutant.f \
	         > $$dir/build.log 2>&1; \
	then result=BROKEN; info="does not compile, see $$dir/build.log"; \
	else \
	  for run in $(MUTANT_RUNS); do \
	    test=$${run%.*}; seed=$${run##*.}; \
	    if grep -q '^FAIL' $(BUILD)/$$run.result; \
	    then skipped=$$((skipped + 1)); continue; fi; \
	    log=$$dir/$$test.$$seed.log; \
	    $(call run_sim,$$test,$$seed,none,$$log,,$$dir/obj/udma_sim); \
	    if [ $$status -ne 0 ]; then \
	      result=CAUGHT; \
	      info="$$test seed $$seed: $$(grep -m1 -E 'ERROR|%Error' $$log | cut -c1-90)"; \
	      break; \
	    fi; \
	  done; \
	fi; \
	[ $$skipped -eq 0 ] || info="$$info ($$skipped runs left out)"; \
	printf '%-7s %-25s %s\n' $$result $* "$$info" > $@

# A patch must apply at its recorded line numbers, or it could land in similar code elsewhere.
# This writes one line per patch that does not.
$(BUILD)/patches.result: FORCE
	@mkdir -p $(BUILD)
	@for p in $(PATCHES); do \
	  if ! out=$$($(PATCH) --dry-run -d $(REPO_ROOT) < $$p 2>&1); \
	  then echo "STALE  $$(basename $$p)  does not apply, recreate it"; \
	  elif echo "$$out" | grep -q offset; \
	  then echo "MOVED  $$(basename $$p)  run make refresh-mutants"; \
	  fi; \
	done > $@

# Rewrite each patch that applies at other line numbers, and print it for review.
# sed keeps the header, which is everything before the first "--- a/" line.
refresh-mutants: $(BUILD)/patches.result
	@cd $(REPO_ROOT) || exit 1; \
	for name in $$(sed -n 's/^MOVED  \(.*\)\.patch .*/\1/p' $<); do \
	  p=$(TB_DIR)/mutants/$$name.patch; dir=$(BUILD)/refresh/$$name; mkdir -p $$dir; \
	  files=$$(sed -n 's|^+++ b/||p' $$p); \
	  cp --parents $$files $$dir; \
	  $(PATCH) -s -d $$dir < $$p || exit 1; \
	  { sed '/^--- a\//,$$d' $$p; \
	    for f in $$files; do diff -u --label a/$$f --label b/$$f $$f $$dir/$$f; done; \
	  } > $$dir/new.patch; \
	  cp $$dir/new.patch $$p; \
	  echo "REFRESHED  $$name.patch"; sed -n '/^--- a\//,$$p' $$p; echo; \
	done
	@! grep '^STALE' $<

# $(CI_RESULTS:.result=.log) is the list of logs that matches the list of result files.
# sed prints the log named at the end of each FAIL line.
ci: $(CI_RESULTS) $(BUILD)/patches.result
	@cat $(CI_RESULTS)
	@echo
	@python3 $(TB_DIR)/error_summary.py $$(sed -n 's/^FAIL .* see //p' $(CI_RESULTS))
	@echo "Known issues seen (not counted as failures):"
	@grep -h '^KNOWN_ISSUE' $(CI_RESULTS:.result=.log) | sed 's/ ([0-9]* mismatches)//' | sort -u
	@grep -h '^NOTE' $(CI_RESULTS:.result=.log) | sort -u || true
	@echo
	@cat $(BUILD)/patches.result
	@failed=$$(cat $(CI_RESULTS) | grep -c '^FAIL'); \
	outdated=$$(grep -c . $(BUILD)/patches.result); \
	echo "Mutant patches: $$outdated out of date of $(words $(PATCHES))"; \
	echo "CI: $$failed failed of $(words $(CI_RESULTS)) runs"; \
	[ $$failed -eq 0 ] && [ $$outdated -eq 0 ]

faults: $(FAULT_RESULTS)
	@cat $^
	@missed=$$(cat $^ | grep -vc '^CAUGHT'); \
	echo "Faults: $$missed not caught of $(words $^)"; \
	[ $$missed -eq 0 ]

mutants: $(MUTANT_RESULTS)
	@cat $^
	@missed=$$(cat $^ | grep -vc '^CAUGHT'); \
	echo "Mutants: $$missed not caught of $(words $^)"; \
	[ $$missed -eq 0 ]

# The data file is emptied first, so that a run that crashes cannot leave old data behind.
# The suffix of a run is its seed, or <baud>_<format> for uart_baud_test.
$(REG_RESULTS): $(COV)/%.result: $(COV_SIM) FORCE | check-solver
	@: > $(COV)/$*.dat; \
	$(call run_sim,$(basename $*),$(call seed_of,$(subst .,,$(suffix $*))),none,$(COV)/$*.log,\
	  +verilator+coverage+file+$(COV)/$*.dat $(call baud_args,$(subst .,,$(suffix $*))),\
	  $(COV_SIM)); \
	if [ $$status -eq 0 ]; then echo "PASS  $*"; else echo "FAIL  $*  see $(COV)/$*.log"; fi > $@

# A failed run still counts, but is listed. ci decides whether the tests pass.
ci_coverage: $(COV_RESULTS)
	@echo "These are the ci runs only. make regression is the one that should cover everything."
	@echo
	@python3 $(TB_DIR)/coverage_report.py $(REPO_ROOT) $(COV) $(COV_RESULTS:.result=.dat)
	@grep -h '^FAIL' $(COV_RESULTS) || true

# One set of simulations gives both the results and the coverage, so this uses the coverage build.
regression: $(REG_RESULTS)
	@cat $(REG_RESULTS)
	@echo
	@python3 $(TB_DIR)/error_summary.py $$(sed -n 's/^FAIL .* see //p' $(REG_RESULTS))
	@python3 $(TB_DIR)/coverage_report.py $(REPO_ROOT) $(COV) $(REG_RESULTS:.result=.dat)
	@failed=$$(cat $(REG_RESULTS) | grep -c '^FAIL'); \
	echo "Regression: $$failed failed of $(words $(REG_RESULTS)) runs"; \
	[ $$failed -eq 0 ]

clean:
	rm -rf $(TB_DIR)/build $(TB_DIR)/coverage_holes_report.txt
