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

## Running it

Run these in `rtl/udma/tb`:

| Command | What it does |
| --- | --- |
| `make ci` | Builds, then runs every test with three fixed seeds. Fails if any run fails. |
| `make test TEST=<name> SEED=<n>` | Builds, then runs one test and prints its log. |
| `make faults` | Builds, then injects faults and checks that each one is caught. |
| `make build` | Only compiles the testbench. |
| `make clean` | Removes `build/`, which holds all output. |
| `make help` | Lists the targets and tests. |

These variables can be set on the command line:

| Variable | Default | Meaning |
| --- | --- | --- |
| `TEST` | `csr_test` | The test that `make test` runs |
| `SEED` | `1` | The seed that `make test` uses |
| `FAULT` | `none` | A fault for `make test` to inject (see `set_fault` in `udma_tb_top.sv`) |
| `WAVES` | `0` | `1` builds with `--trace-fst` and makes `make test` write an FST file |
| `CI_SEEDS` | `1 2 3` | The seeds that `make ci` uses |
| `JOBS` | number of CPUs (`nproc`) | Threads that Verilator uses to compile the testbench |
| `VERILATOR` | `verilator` | The Verilator executable |

### Output

Everything goes in `build/`:

- `obj/udma_sim` is the simulator. With `WAVES=1` it is built in `obj_waves/` instead,
  so switching between the two does not force a rebuild.
- Each run writes `<test>.<seed>.log`, or `fault.<fault>.<test>.log` for `make faults`.
- `make ci` and `make faults` also write a one-line `.result` file per run,
  and print all of them at the end.
- `WAVES=1` writes `<test>.<seed>.fst`.
  Only FST is supported; it can be viewed with GTKWave or Surfer.

A run passes only if the simulator exits cleanly, prints `TEST_PASS`, and does not print `TEST_FAIL`.
For `make faults`, a fault counts as caught only if a checker reported it with `TEST_FAIL`.

### Running in parallel

Each run of `make ci` and `make faults` is a separate Make target,
so `make -j<n> ci` runs up to `<n>` simulations at once.
Make runs one at a time unless you add `-j`.
Choose `<n>` to suit the machine, and leave room for other users on a shared one.

`JOBS` is separate: it sets the threads for the Verilator compile, not the number of simulations.
On a shared machine, you may want to set it lower than its default, for example `JOBS=4`.

The tests are in `rtl/udma/tests`:

| Test | What it covers |
| --- | --- |
| `csr_test` | Every register of all ten blocks, clock gating, peripheral reset and unmapped slots |
| `uart_test` | TX and RX, all data widths, parity, stop bits, polled receive and parity errors |
| `qspi_test` | Flash ID, status, program, read and erase, on one and four lanes |
| `i2c_test` | Writes, reads with repeated START, transfers up to the maximum repeat count, and a target that does not answer |
| `concurrent_test` | The UART, QSPI and I2C tests on both instances of each, all at once |

The seed sets the data, the clock periods, the L2 grant delays
and the power-up value of every flop.

## How checking works

Tests only start activity. The scoreboard predicts the result and does the checking:

- It decodes register writes, and reads each transfer's buffer from L2 when its channel starts.
- It compares pin activity with that prediction,
  and compares what the DUT writes to L2 with what the peripheral models sent.
- Every L2 access must belong to an active channel and have the next expected address.
- Every event must be predicted, and every predicted event must happen.
- At the end of a test, nothing may be left over, and the flash contents must match.

Tests directly check only register values, such as the UART's `DATA` register.

To debug a failure, run the simulator directly with the plusargs listed in `udma_tb_top.sv`,
and add `+TRACE`. This prints register writes and L2 accesses.
To reproduce a run from `make`, pass the same seed plusargs that it does:

```
build/obj/udma_sim +TEST=uart_test +verilator+seed+2 +verilator+rand+reset+2 +TRACE
```

## Known issues

`init_known_issues` in `udma_tb_pkg.sv` lists where the RTL
is known to differ from the CORE-V-MCU User Manual or to misbehave.
The User Manual (`docs/doc-src`) is the only reference for CSR behavior.
It does not cover the filter, so the filter's checks follow the RTL.
`make ci` reports these without failing, and any other mismatch fails the run.
When an issue no longer occurs, the log says so and the entry should be removed.

One entry affects how the testbench drives the DUT.
With `QSPI_EN_RACE`, setting `EN` and a new `DATASIZE` in the same write
can make the first beat use the old size.
The `start_channel` task therefore writes `DATASIZE` first and sets `EN` in a second write.

## Limits

- L2 grants are random, but read data always comes one cycle after the grant.
  The TX channel logic needs that fixed latency.
- Verilator has no X or Z values, so undriven signals are only noticed where a test looks for them.
- SDIO, camera and filter have register checks only, with no data transfers.
- The SDIO command registers are write-only, so their contents are not checked.
- `REG_CFG_EVT` is checked as a register, but event matching on `event_data_i` is not tested.
- These are not tested:
  - continuous mode
  - UART overflow
  - QSPI repeat, check, wait, full-duplex and `SETUP_UCA`/`SETUP_UCS` commands
  - QSPI chip selects other than the one wired to each flash
  - I2C arbitration loss and clock stretching
- There is no functional or code coverage yet.
