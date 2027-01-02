<!--
Copyright 2026 Eclipse Foundation

This repository and the accompanying materials are made available under
the terms of the Solderpad-2.1 License which accompanies this
distribution, and is available at https://solderpad.org/licenses/SHL-2.1/

AI Disclosure: This file was largely AI-generated. The AI-generated
portions are made available under CC0-1.0 and not subject to the
repository's license. The human contributor has reviewed and verified
that the content is correct.

SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1 AND CC0-1.0
Assisted-by: Anthropic Claude Opus 5.5
-->

# uDMA subsystem testbench

A self-checking SystemVerilog testbench for `udma_subsystem`, run with Verilator.

This file describes how to run it, what the tests cover, and how to read the results.
**[Theory of operation](theory_of_operation.md)** explains how it works inside and how to extend it,
with a block diagram.

## Requirements

- Verilator 5.054 or later.
- The Z3 constraint solver, as the `z3` program.
  `random_test` uses `randomize()`, and Verilator's simulator runs a solver for it.
  Most Linux distributions package it, for example as `z3` for `apt` or `dnf`.
  To use another solver, set `VERILATOR_SOLVER` to its command line; the default is `z3 -in`.
  Without a solver, `randomize()` fails, so every target that runs a simulation checks first.
- GNU Make, `patch` and `python3`. Verilator needs `python3` as well.

## Running it

Run these in `rtl/udma/tb`:

| Command | What it does |
| --- | --- |
| `make ci` | Builds, then runs every test with three fixed seeds, and `random_test` with eight. Fails if any run fails, or if a mutant patch is out of date. |
| `make test TEST=<name> SEED=<n>` | Builds, then runs one test and prints its log. |
| `make regression` | Runs the `make ci` tests, and `uart_baud_test` with all 28 combinations of baud rate, parity and stop bits. Reports the coverage of them all. Fails if any run fails. |
| `make faults` | Builds, then injects faults and checks that each one is caught. |
| `make mutants` | Puts known bugs into copies of the RTL, one at a time, and checks that a test fails. |
| `make refresh-mutants` | Updates the mutant patches whose RTL lines have moved. |
| `make ci_coverage` | Runs the `make ci` tests in a separate build, and reports how much of the RTL and its features they use. |
| `make build` | Only compiles the testbench. |
| `make clean` | Removes `build/` and `coverage_holes_report.txt`, which hold all output. |
| `make help` | Lists the targets and tests. |

These variables can be set on the command line:

| Variable | Default | Meaning |
| --- | --- | --- |
| `TEST` | `csr_test` | The test that `make test` runs |
| `SEED` | `1` | The seed that `make test` uses |
| `BAUD`, `FORMAT` | `115200`, `8N1` | The combination that `make test TEST=uart_baud_test` runs. `FORMAT` is `8N1`, `8N2`, `8E1` or `8E2`: 8 data bits, no or even parity, and 1 or 2 stop bits |
| `FAULT` | `none` | A fault for `make test` to inject (see `set_fault` in `udma_tb_top.sv`) |
| `MAX_ERRORS` | set by the test | `make test` ends the simulation after this many errors, or never if `0` |
| `WAVES` | `0` | `1` builds with `--trace-fst` and makes `make test` write an FST file |
| `CI_SEEDS` | `1 2 3` | The seeds that `make ci`, `make mutants` and `make ci_coverage` use |
| `RANDOM_SEEDS` | `1 2 3 4 5 6 7 8` | The seeds of `random_test` in those targets |
| `JOBS` | half the CPUs (`nproc` / 2), at least 1 | Threads that Verilator uses to compile the testbench |
| `VERILATOR` | `verilator` | The Verilator executable |

### Output

Everything goes in `build/`, except `coverage_holes_report.txt` (see [Coverage](#coverage)):

- `obj/udma_sim` is the simulator. With `WAVES=1` it is built in `obj_waves/` instead,
  so switching between the two does not force a rebuild.
- Each run writes `<test>.<seed>.log`, or `fault.<fault>.<test>.log` for `make faults`.
- `make ci` and `make faults` also write a one-line `.result` file per run,
  and print all of them at the end.
- If any run fails, `make ci` then lists each distinct error once (`error_summary.py`),
  with the runs that reported it.
  Errors that differ only in numbers, such as addresses, data and counts, count as one.
  The first error of each run is marked with `*` and listed first,
  so a new problem stands out among known bugs.
- `make ci_coverage` and `make regression` write everything to `coverage/`,
  including their own simulator.
- `WAVES=1` writes `<test>.<seed>.fst`.
  Only FST is supported; it can be viewed with GTKWave or Surfer.

A run passes only if the simulator exits cleanly, prints `TEST_PASS`, and does not print `TEST_FAIL`.
For `make faults`, a fault counts as caught only if a checker reported it with `TEST_FAIL`.
If the test already fails without the fault, the result is `INVALID`.

### Running in parallel

Each run of `make ci`, `make regression`, `make faults` and `make ci_coverage`, and each mutant,
is a separate Make target,
so `make -j<n> ci` runs up to `<n>` simulations at once.
Make runs one at a time unless you add `-j`.
Choose `<n>` to suit the machine, and leave room for other users on a shared one.

`JOBS` is separate: it sets the threads for the Verilator compile, not the number of simulations.
Its default leaves half the CPUs free for other work; set it with, for example, `JOBS=4`.

The tests are in `rtl/udma/tests`:

| Test | What it covers |
| --- | --- |
| `csr_test` | Every register of all ten blocks, clock gating, peripheral reset and unmapped slots |
| `uart_test` | TX and RX with every combination of data width, parity and stop bits, polled receive, characters lost from the DATA register and from a transfer to L2, and parity errors, at 115200 baud |
| `uart_baud_test` | One combination of baud rate, parity and stop bits; see below |
| `qspi_test` | Flash ID, status, program, read and erase, on one and four lanes; full duplex; receive while L2 accepts no writes |
| `qspi_cmd_test` | Every QSPI command: all SPI modes, dividers, word sizes, bit orders and chip selects, `SPI_CMD_TX_DATA` that ends partway through an L2 access, repeat loops, data checks, waits, channels set up by commands, and register writes at the same time; see below |
| `i2c_test` | Writes, reads with repeated START, transfers up to the maximum repeat count, a target that does not answer, and bytes that arrive late from L2 |
| `i2c_bus_test` | I2C at 100 kHz and 400 kHz: 10-bit addresses, command lists split over several transfers, repeat count 0, waits for a time or an event, clock stretching, arbitration and soft reset; see below |
| `core_test` | Continuous mode on every UART, QSPI and I2C channel; `CLR` on the UART and QSPI RX channels and the UART TX channel; QSPI transfers whose size is not a multiple of `DATASIZE`; and unaligned QSPI command lists; see below |
| `filter_test` | The uDMA Filter, on operands from L2: every mode, signed and unsigned, with all data sizes and alignments; sliding and circular windows; the threshold unit; and the `STATUS` flag; see below |
| `concurrent_test` | The UART, QSPI and I2C tests on both instances of each, all at once |
| `random_test` | Random transfers on all six instances at once, with a random L2 grant rate; see below |

The seed sets the data, the clock periods, the L2 grant delays
and the power-up value of every flop.

### UART baud rates

The UART tests choose a baud rate, and calculate `DIV` from the peripheral clock
with the formula in the User Manual.
No test goes above 115200 baud, the highest rate that the manual supports.
The link partner runs at the exact baud rate, so the DUT differs from it by up to about 1%,
because `DIV` is an integer.

`uart_test` and `uart_baud_test` run the system clock at 50 MHz and the peripheral clock at 5 MHz,
each within 0.5%.
The other tests run faster clocks, which the UART shares with the QSPI and the I2C.

`uart_baud_test` runs only in `make regression`, once for each combination of
300, 2400, 9600, 19200, 38400, 57600 or 115200 baud, parity off or on, and 1 or 2 stop bits.
Each run sends 256 characters in both directions at once, on both UARTs,
but only 64 at 2400 baud and 16 at 300 baud.
Over the 28 runs, the DUT receives 10,880 characters and sends as many.
The gap before each character that the DUT receives is random:
about 70% follow the previous one with no gap, and the rest wait for up to ten bits.
Most of the time goes to 300 baud, so use `-j`.

### I2C bus conditions

`i2c_bus_test` calculates the clock divider for each bus speed from the peripheral clock,
with the formula in the User Manual.
The peripheral clock is just under 8 MHz, so 100 kHz gives a divider of 19,
and 400 kHz gives 4, the smallest that the manual allows.
Its I2C model does what other devices on a real bus can do:

- It answers a 7-bit and a 10-bit address.
- It stretches the clock: it holds SCL low after a random 30% of the SCL falls,
  for up to three bits.
- A second controller sends a START together with the DUT's.
  Either can win: the DUT can lose in the address or in a data byte.
  The DUT is set to the bus speed, or to 10% less.

After it loses arbitration, the DUT needs a soft reset (`SETUP.RESET`) before the next transfer.
The test also gives a soft reset at a random point of a write,
and checks that the transfers after it are correct.

For `I2C_WAIT_EV`, the test sends event IDs to the DUT, as the SoC's event controller does.

### QSPI commands

Each QSPI port has a flash and an SPI device:
see [The plan and the SPI interface](theory_of_operation.md#the-plan-and-the-spi-interface).
`qspi_cmd_test` uses the SPI device for all settings that the flash does not support,
and to play a flash that is busy after a write.

### Continuous mode

In continuous mode, a channel loads its next buffer from its registers without a new start.
`core_test` gives each channel four buffers in a row:
the second and the fourth have a new address and size, and the third is the second one again,
without any register write.
Software must write the registers of the next buffer after one channel event and before the next,
so the test reports an error if it was too slow itself.

### Odd sizes and unaligned command lists

`core_test` runs the QSPI RX and TX channels with 2 and 4 bytes in each L2 access,
for every size from one byte to three accesses, at every alignment.
When the size is not a multiple of the access, the last access is shorter.

The test also places QSPI command lists at each offset from a word boundary.

### Filter

`filter_test` runs the Filter on random data from one or two L2 buffers.
It also runs an example of what software would use it for:
it turns the readings of an ADC into millivolts.
The modes that accumulate give one result for each window of operands.
They run with linear, sliding and circular windows,
and always include windows of one, two, three and four elements,
because several of those can be on their way from L2 at once.
The test also covers the threshold unit,
which writes 1 for each result above a threshold and 0 for the others, and can count the ones.
The threshold is always one of the results, so that a result equal to it is tested too.
Some operations only count, and write nothing to L2.
Their count must be final when the end-of-transfer event comes,
and must not be disturbed by an operation that was started before the last one ended.
What it leaves out is listed under [Limits](#limits).

### Random transfers

`random_test` picks the settings of each transfer with `randomize()`,
from the constraints in `random_test.svh`:
baud rates, dividers, character formats, lengths, buffer alignment, lanes, SPI mode,
which flash operation, QSPI word sizes, bit orders and repeat loops,
continuous mode, odd sizes, unaligned QSPI command lists,
10-bit I2C addresses, I2C clock stretching,
and how often and for how long L2 grants requests.
The constraints favor the edges of each range,
such as one-byte transfers and dividers either side of an 8-bit boundary,
and keep slow settings short.
Each transfer prints its settings to the log,
and the run starts no new transfer after 30 ms of simulated time.
For a new feature, add its settings and constraints there, along with its directed tests.

## Debugging

To see every error of a failing run, use `make test TEST=<name> SEED=<n> MAX_ERRORS=0`.
Otherwise the simulation ends after a few errors:
see [How a simulation ends](theory_of_operation.md#how-a-simulation-ends).

For more detail, run the simulator directly with the plusargs listed in `udma_tb_top.sv`,
and add `+TRACE`. This prints register writes and L2 accesses.
To reproduce a run from `make`, pass the same seed plusargs that it does:

```
build/obj/udma_sim +TEST=uart_test +verilator+seed+2 +verilator+rand+reset+2 +TRACE
```

## Mutants

`make faults` corrupts signals at the edges of the DUT, which shows that the checkers work.
`make mutants` asks a harder question: if the RTL had this bug, would `make ci` fail?

Each patch in `mutants/` puts one bug into a copy of the RTL under `build/mutants/`.
The RTL itself is never changed.
Patches named `pr<number>_...` bring back bugs that were fixed by that pull request.
Each mutant gets its own build, then runs the `make ci` tests until one fails:

| Result | Meaning |
| --- | --- |
| `CAUGHT` | A test failed. The line shows which one, and its first error. |
| `MISSED` | Every test passed, so the testbench has a gap. |
| `STALE` | The patch no longer applies, because the RTL has changed. |
| `BROKEN` | The patched RTL does not compile. |

Tests that fail on the unmodified RTL are left out, because they would "catch" every mutant.
The target fails unless every mutant is caught.

To add a mutant, change a copy of the RTL file and save the difference as `mutants/<name>.patch`,
with paths relative to the repository root (`a/rtl/...` and `b/rtl/...`).
Start the file with the license header and a comment that says what the bug is.

### Keeping the mutants up to date

`make ci` does not run the mutants, but it does check that every patch still fits the RTL.
It fails if one does not:

| Result | Meaning | What to do |
| --- | --- | --- |
| `MOVED` | The patch applies, but not at its recorded line numbers. | Run `make refresh-mutants`, and check that each patch it prints still changes the intended code. |
| `STALE` | The patch does not apply. | Recreate the bug in the new RTL, using the comment in the patch as the guide. |

When the RTL or the testbench changes:

- **Any RTL change:** update the patches that no longer fit in the same pull request.
- **A bug fix:** add a test that fails without the fix,
  and a `pr<number>_...` mutant that brings the bug back.
  The mutant is usually the fix in reverse.
- **A new feature:** add mutants for it along with its tests.
- **Before merging:** run `make mutants` for any change to the uDMA RTL or this testbench.
  Only this shows patches that are `BROKEN`, and bugs that the tests no longer catch.
- **Deleting a mutant:** do this only if its feature is gone or no test could detect the bug,
  and give the reason in the commit message.
  Never delete one just because it is `MISSED`.

## Coverage

`make regression` is the run that should cover everything.
`make ci_coverage` is quicker: it runs only the tests and seeds of `make ci`,
so it always misses some baud rates and character gaps.
Both print the same report.
It is only a report: there is no minimum, and low coverage never makes a target fail.
It needs `python3`, which Verilator needs as well.

**Code coverage** shows which lines ran, and which way each branch went, for each RTL file.
Only the RTL counts: the testbench, the tests and the flash model are left out.
SDIO and Camera are listed apart from the rest, because they have register tests only.
So is the Filter, which is only partly tested.

Two files help to close the holes in code coverage:

- `coverage_holes_report.txt` lists every line and branch that no run reached,
  first those without a reason.
  Each `make ci_coverage` or `make regression` writes it again, so it is not committed.
- `coverage_exclusion_rationale.txt` is maintained by hand, and is committed.
  It lists the code that is deliberately excluded, with the reason for each exclusion:
  the User Manual says that its behaviour is UNDEFINED, or no test could reach it.
  It is not a waiver, but it can be used to create one.

The summary counts the uncovered lines with and without a reason separately.
Excluded code still counts as not covered in the percentages.
`coverage_exclusion_rationale.txt` quotes the code instead of giving line numbers.
If the code changes, or is covered after all, the summary lists the entry as out of date.
The UART, QSPI, I2C and uDMA core should have no uncovered line without a reason.
For a new uncovered line, write a test.
Add an entry to `coverage_exclusion_rationale.txt` only if the line is deliberately excluded:
its behaviour is UNDEFINED, or no test could reach it.
If the environment cannot cover it yet, leave it without a reason.

**Functional coverage** shows which of the User Manual's features were used,
such as transfer lengths, buffer alignments, character formats and commands.
It is measured by the covergroups in `udma_coverage.svh`,
which the scoreboard samples when it predicts the effect of a register write or a command.
A feature that is not used is listed, even if the scoreboard cannot predict it yet.
`build/coverage/functional.txt` lists every bin with its number of hits.
A separate table shows which of the 28 UART combinations were run:
`make regression` runs them all, and `make ci_coverage` shows those that `make ci` runs.

Things to know when reading the report:

- A line that ran has not necessarily been checked. `make mutants` tests that.
  For example, `csr_test` writes random values to registers that can start parts of a block,
  but the scoreboard does not follow the data.
- What runs before the last reset pulse is not counted.
  The random power-up values would otherwise run code that no test asked for.
- Code that is not built is not listed, such as the I2S and eFPGA channels.
- The last table shows what each further seed of a test adds.

For a new feature, add its bins to `udma_coverage.svh` along with its tests.

## Known issues

`init_known_issues` in `udma_tb_pkg.sv` lists where the RTL
is known to differ from the CORE-V-MCU User Manual or to misbehave.
The User Manual (`docs/doc-src`) is the only reference for CSR behavior.
It does not cover the Filter, so the Filter's checks follow
`rtl/udma/udma_filter/docs/FILTER_reference.xlsx` and the comments in the RTL.
`make ci` reports these without failing, and any other mismatch fails the run.
When an issue no longer occurs, the log says so and the entry should be removed.

## Limits

- L2 grants are random, but read data always comes one cycle after the grant.
  The TX channel logic needs that fixed latency.
- Simulation is two-state: an uninitialized or undriven signal has a random 0 or 1, not X.
  It is only noticed if a check fails because of it, and that can depend on the seed.
  The build does stop on a signal that nothing drives (`UNDRIVEN`),
  apart from those waived, with reasons, in `udma_tb.vlt`.
  Verilator handles `1'bz` on simple tristate nets, such as the QSPI data lines.
  Its `--fourstate` option is still under development, and has no effect on simulation in 5.054.
- SDIO and Camera have register checks only, with no data transfers.
- These parts of the Filter are not tested: bypass, the 2D address modes,
  and operands from a stream.
  The threshold unit is not tested with windows or the modes that accumulate.
  An operation is started while another one runs only if both of them just count.
  The Filter runs only in `filter_test`, and never together with other transfers.
- The SDIO command registers are write-only, so their contents are not checked.
- Event matching on `event_data_i` (`REG_CFG_EVT`) is tested only with `SPI_CMD_WAIT`
  and `I2C_WAIT_EV`.
- `CLR` is not tested on the I2C channels, because its bit differs between the manual and the RTL
  (`I2C_CLR_BIT` in the known issues), nor on the QSPI TX and command channels.
- Odd sizes are not tested in continuous mode.
- No test runs a transfer past the top of L2, because the manual says that this is UNDEFINED.
  `uart_test` runs one TX and one RX transfer that end on its last byte.
- These are not tested:
  - two QSPI chip selects at once
  - `I2C_CMD_WAIT` and `I2C_WAIT_EV` anywhere but between a STOP and a START, which is UNDEFINED
- Coverage has no minimum yet, and does not include signal toggles or the terms of an expression.
