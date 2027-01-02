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
Assisted-by: Anthropic Claude Opus 5.6
-->

# uDMA subsystem testbench: theory of operation

This document explains how the testbench works, and how to extend it.
It is for verification engineers who know SystemVerilog but are new to this testbench.
To run it, see [README.md](README.md),
which also describes the tests, the mutants, the coverage reports and the known limits.

**This is not a UVM verification environment.**
It does not use the UVM library, and has no agents, sequences, phases, factory or configuration database.
Knowing UVM may still help, because the division of work is similar:
see [Compared with UVM](#compared-with-uvm).

The main idea is that **tests only start activity**.
The scoreboard watches the DUT's registers, L2 port, events and pins.
From the register writes and the contents of L2, it predicts what the DUT must do,
and it reports anything that is different, missing or extra.
So a new directed test usually needs no checking code of its own.

## Block diagram

![Block diagram of the uDMA testbench](images/udma_tb_block_diagram.svg)

| Block | File | What it does |
| --- | --- | --- |
| `udma_tb_top` | `udma_tb_top.sv` | Holds the DUT, the interfaces and the flash models. Generates the clocks and reset, injects faults, and runs the test named by `+TEST` |
| Tests | `../tests/*.svh` | One class each, extending `udma_test_base` |
| `udma_env` | `udma_env.svh` | The tasks that tests call: register access, L2 buffers and complete transfers. Also recovers from failures, and ends the simulation |
| `udma_reg_model` | `udma_reg_model.svh` | A table with the address, reset value and writable bits of every CSR. Only `csr_test` uses it |
| `udma_scoreboard` | `udma_scoreboard.svh` | Monitors, predicts and compares |
| `udma_channel` | `udma_scoreboard.svh` | The state of one DMA channel: its transfers in progress and, for RX, the bytes that L2 must receive |
| `udma_flash_ref` | `udma_scoreboard.svh` | Predicts what the flash returns, and what it holds at the end |
| `udma_coverage` | `udma_coverage.svh` | The covergroups, sampled mostly by the scoreboard |
| `udma_tb_apb_if` | `udma_tb_apb_if.sv` | The APB bus, with a task that makes one access |
| `udma_l2_if` | `udma_l2_if.sv` | The L2 memory, with random grants and checks of the bus protocol |
| `udma_event_if` | `udma_misc_ifs.sv` | The event lines from the DUT, and the event IDs that the SoC's event controller sends to it |
| `udma_uart_if` | `udma_uart_if.sv` | The UART's link partner |
| `udma_spi_if` | `udma_spi_if.sv` | An SPI device, and the checks of the QSPI pins |
| `serial_NOR_flash` | `tb/qspi_model` in the top directory | A flash model from the CORE-V-MCU testbench. `udma_flash_if` (`udma_misc_ifs.sv`) gives read access to its memory |
| `udma_i2c_if` | `udma_i2c_if.sv` | An I2C target, and a second controller for arbitration |
| Checks inside the DUT | `udma_checks.sv` | Assertions on internal signals, attached with `bind` |

`udma_tb_pkg.sv` holds what all of these share: types, addresses, command encodings
and the reporting functions. It also includes the four class files,
while `udma_tests_pkg.sv` includes the tests.

The DUT supports nine peripherals:
two UARTs, two QSPIs, two I2C controllers, one SDIO, one Camera and one Filter.
Everything that belongs to a UART, a QSPI or an I2C controller is an array
with an index `i` of 0 or 1, in the DUT and in the testbench.
Unlike the other peripherals, the Filter has no I/O pins:
it reads its operands from L2, and writes its results there.
Currently the SDIO and Camera are exposed to register tests only:
the testbench keeps their pins idle, and the scoreboard has no channels for them.

## Compared with UVM

| UVM | Here |
| --- | --- |
| Test | A class that extends `udma_test_base`, with one task, `run` |
| Sequence | A task, in the test or in `udma_env` |
| Sequence item | The arguments of a task, such as a list of QSPI commands |
| Driver | A task in an interface, such as `udma_tb_apb_if::transfer` or `udma_uart_if::send` |
| Monitor | `udma_scoreboard::run` for APB, L2 and events. The UART and I2C interfaces decode their own pins |
| Agent | None. The nearest is a bus interface, which both drives and observes |
| Scoreboard and predictor | `udma_scoreboard` |
| Register model | `udma_reg_model` for `csr_test`, and the scoreboard's register shadow for predictions |
| Coverage collector | `udma_coverage` |
| Virtual interface from the configuration database | A handle that `udma_tb_top` sets directly in `udma_env` |
| Factory | `create_test` in `udma_tests_pkg.sv`: a `case` statement on the test's name |
| Phases, objections | None. The simulation ends after the test's `run` returns |
| `` `uvm_error `` | `tb_error` |

Do not take the comparison too far:

- There is no transaction-level connection between the parts.
  The scoreboard reads interface signals and queues, and `udma_env` calls its functions.
- The scoreboard also **drives**, indirectly: the plan that it gives to `udma_spi_if`
  holds the words that the SPI device sends. It also keeps the UART link partner's
  baud rate and format the same as the DUT's.
- The environment depends on the scoreboard:
  it waits until the scoreboard's predictions have been met, instead of for a fixed time.

## Who does what

**A test** decides what to transfer, in which order and with which settings, and starts it.
It may change how L2 behaves, for example by setting `grant_percent` or `hold_wo` in `udma_l2_if`.
It checks only what the scoreboard cannot predict,
such as the value of a status register, or the longest time that a wait may take.

**`udma_env`** turns that into register writes and memory contents.
It chooses the L2 addresses, encodes QSPI and I2C commands, and waits for the end of a transfer.

**`udma_scoreboard`** never starts anything in the DUT. It is told very little by the test.
There are three main exceptions, all things that no register write shows:

- `udma_env::uart_send` calls `expect_uart_rx` before the link partner sends a character.
- `i2c_bus_test` calls `expect_i2c_arbitration_loss` when the second controller is going to win.
- `qspi_cmd_test` sets `spi_busy_reads` to make the SPI device play a busy flash.

In `csr_test`, which writes random values to registers without wanting transfers,
`csr_mode` turns the predictions off.

**The interfaces** behave as the device at the other end of the wires,
and check the rules of their own bus.

### Who fills L2

L2 is an array of bytes in `udma_l2_if`. There is no bus access from the testbench:
the environment writes the array directly, as software would have done before starting a transfer.

| Contents | Written by |
| --- | --- |
| Random bytes in all of L2, at the start | `udma_tb_top` |
| Data to transmit | `udma_env::store`. The test supplies the bytes, often from `random_bytes` |
| QSPI and I2C command lists | `udma_env::store`. The test chooses the commands, and functions such as `qspi_send` and `i2c_write_cmds` encode them |
| Received data | The DUT |

The exception is `core_test`, which writes the buffers of its continuous transfers itself.

`udma_env::alloc` gives each transfer its own buffer, in order from address `0x1000`.
No two buffers overlap or share a word.
Nothing is freed: when a buffer would not fit, allocation starts again at `0x1000`,
and nothing checks that the reused memory is no longer in use.
Each restart is logged, and the end of each test logs the number of restarts
and the highest address reached.

The top 4 KB of L2 is kept for `alloc_top`, which places a buffer so that it ends
on the last byte of L2.

## One transfer, step by step

This example reads data from the flash, as `qspi_test::read_data` does.
It uses two DMA channels: the command channel reads a list of QSPI commands from L2,
and the RX channel writes the received data to L2.

![One QSPI transfer through the uDMA testbench](images/udma_tb_qspi_transfer.svg)

1. The test makes a list of commands: send the read opcode and the address, then receive `n` bytes.
   It passes the list to `udma_env::qspi_frame`,
   which adds the configuration and chip-select commands.
2. `qspi_start` allocates a buffer for the received data, and starts the RX channel:
   it writes `SADDR`, `SIZE`, and `CFG` with `EN` = 1.
   The scoreboard sees the write to `CFG`. From its register shadow it takes the address and size,
   and it marks the channel as busy and expects one RX event.
   It cannot predict the data yet.
3. `qspi_start` stores the command list in L2.
4. It starts the command channel in the same way.
5. The scoreboard sees that write too. It reads the whole command list from L2 at once, and decodes it
   (`predict_qspi`). From that it works out:
   - the **plan**: everything that must happen on the pins, in order
   - the bytes that the flash returns, which the RX channel must then write to L2
   - the events: one for the command channel, and one for the end of the transfer
6. It puts the plan in `udma_spi_if`. All of this happens before the DUT has read its first command.
7. The DUT reads the command list. Each read must be at the next address of an active channel.
8. The DUT carries out the commands on its pins.
   `udma_spi_if` compares each chip select, word and dummy clock with the first item of the plan,
   and removes the item when it is complete. The flash model answers.
9. The DUT writes the received data to L2.
   The scoreboard compares the address and value of each byte with its prediction.
10. The DUT raises its events, and the scoreboard counts them.
    An event that is not expected is an error.
11. `qspi_finish` has been waiting for the plan to be empty, for the RX and command channels to finish,
    and for the end-of-transfer event. It returns, and so does the test's call.
12. At the end of the test, `final_checks` reports everything that was predicted but never happened.
    It also compares the memory of the flash model with `udma_flash_ref`.

If the DUT returned wrong data in step 8 or 9, the error would appear in step 9.
If it sent a wrong address to the flash, the error would appear in step 8.

### The plan and the SPI interface

The plan (`udma_spi_plan`) is a queue of items. There are four kinds:

| Item | Meaning |
| --- | --- |
| `PinSelect` | A chip select falls. Gives the chip select, the SPI mode and the clock period |
| `PinWord` | One word. Gives its length, lanes, bit order and direction, the word that the DUT must send, and the word that the device replies |
| `PinDummy` | Dummy clocks |
| `PinDeselect` | The chip select rises |

Each item can also give the least number of SPI clocks to wait before it,
from `CS_WAIT` or `SPI_CMD_WAIT`.

Each QSPI port has a flash on the chip select with the port's own number,
and an SPI device that answers on the other three:

- **Flash:** `serial_NOR_flash` drives the pins, as a real flash would.
  The replies in the plan come from `udma_flash_ref`.
  They are not driven, but the scoreboard uses the same bytes to check the data in L2.
  The flash works only in SPI modes 0 and 3, with 8-bit words and the MSB first.
- **SPI device:** `udma_spi_if` drives the replies itself, from the plan.
  A real device knows from its opcodes how many lanes to use and in which direction.
  This one knows it from the plan, so it supports every word size, bit order and mode of the QSPI.

`udma_spi_if` also checks that only one chip select is active, and the period of the SPI clock.

The scoreboard carries out repeat loops itself, so the plan holds every repeat.
It evaluates `SPI_CMD_RX_CHECK` on the predicted reply, to know when that command ends a loop early.
It cannot know how long a real flash stays busy after a write.
To test a loop that reads a status register until the flash is ready,
the SPI device plays a flash that is busy for a chosen number of reads.

## How each kind of traffic is checked

### Register writes and channels

The scoreboard keeps the last value written to each register in a shadow.
A write to a channel's `CFG` with `EN` = 1 starts a prediction, in `start_channel`.
`SPI_CMD_SETUP_UCA` and `SPI_CMD_SETUP_UCS` do the same from within a command list.

### L2

- Every access must belong to an active channel and have the next expected address.
- Each byte written must have the predicted value, and no byte outside the buffer may be written.
- The uDMA core splits an unaligned access over two words.
  If the last access is short and fits in the first word,
  the core still makes a second write, with no byte enabled.
  The scoreboard accepts that write only there, and reports any other write with no byte enabled.
- `udma_l2_if` checks the protocol: a request must stay up and unchanged until its grant,
  and its address must be aligned and inside L2.

### Events

The scoreboard counts the expected and the actual events of each line.
More events than expected is an error at once, and fewer is an error at the end of the test.

### UART

- **TX:** when the channel starts, the scoreboard reads the buffer from L2.
  `udma_uart_if` decodes the characters from the pin, which must match in order.
  It checks the start, parity and stop bits itself.
- **RX:** `expect_uart_rx` adds each character to the data that must reach L2,
  just before the link partner sends it.
- A UART that receives a character while its RX FIFO is full drops it and flags an overflow.
  This is legal, so the scoreboard removes that character from its prediction,
  and expects the error event if `ERR_IRQ_EN` is set.
  `udma_env::uart_rx` sends another character for each loss, so that the transfer completes.
  The scoreboard learns of the overflow from the receiver's flag inside the DUT,
  because no output shows it while the error interrupt is off.
- Tests check the `DATA`, `VALID` and `ERROR` registers themselves.

### QSPI

See [The plan and the SPI interface](#the-plan-and-the-spi-interface).

### I2C

- When the TX channel starts, the scoreboard decodes the command list
  into the START, STOP, write and read items that must appear on the bus.
  `udma_i2c_if` reports what it sees as the same kind of items, and they must match in order.
- The target in `udma_i2c_if` has a small memory of its own.
  It reports each byte that it sends, and the scoreboard then expects that byte in L2.
- After each byte that the DUT reads, the scoreboard checks that it sends the acknowledge bit
  that the command asks for.
- For `I2C_WAIT_EV`, the scoreboard compares each event ID sent to the DUT with `REG_CFG_EVT`,
  and reports an error if the bus becomes active before the right event.
- `udma_i2c_if` checks that SDA is stable for at least 50 ns before SCL rises.
  This is the shortest setup time that any I2C mode up to Fast-mode Plus allows.
  It also checks the shortest time that SCL is high, if the test sets a limit for the bus speed.

### Filter

- When software starts the Filter, the scoreboard reads the operands from L2
  and calculates the results, which must then be written to L2.
  It expects the operands to be read window by window, as one L2 transfer for each window.
- The Filter's three channels have no events of their own.
  The scoreboard expects one event for the whole operation.
  It can come before the last results are in L2, so `filter_wait` waits for both.
- The Filter can hold one more operation while it runs one.
  The scoreboard predicts it when it is started,
  and its L2 accesses, results and event follow those of the first.
- If the threshold unit is used, the scoreboard expects its ones and zeros in L2,
  unless the operation only counts,
  and the ACT event if the count reaches `COUNT`.
  It keeps the count in `filter_ones`, for the test to compare with `BINCU_VAL`.
- The scoreboard reports an error if a test uses a setting that it cannot predict.

### Continuous mode

The scoreboard takes the next buffer from the register shadow at each channel event,
or stops the channel if `CONTINUOUS` is now 0.
From there, the buffer is predicted and checked as for any other transfer.
A register write in the same clock cycle as the event, or in the one before,
may be too late for the DUT but not for this model, so a test must not write then.

### Checks inside the DUT

`udma_checks.sv` uses `bind` to attach checks to signals inside the DUT, so the RTL is not edited.
A failed check is an ordinary error: it fails the test, and the message names the instance.

| Where | What is checked |
| --- | --- |
| Arbiters | One grant at a time, only to a requester, and nobody is granted twice while another requester waits |
| TX and RX channels | A waiting channel is served within a fixed number of cycles, not counting those in which the L2 withholds its grant |
| TX channels | Read data goes back to the channel that asked, in order, and only when that channel can take it |
| RX channels | One channel is accepted at a time, and only while it offers data |
| TX FIFOs (`io_tx_fifo`) | Never overflow, never request more than they have room for, and hold each request until its grant |
| Clock-crossing FIFOs (`udma_dc_fifo`) | Data comes out complete, in order, and is held until accepted |
| I2C receive | Data is held until accepted |
| UART receive | Data is lost only if the overflow error is raised |
| QSPI receive | Data is never lost, because the SPI clock stops while the FIFO is full |

## Life of a simulation

1. `udma_tb_top` picks the clock periods at random, in a range that depends on the test,
   and fills L2 with random bytes.
2. `apply_reset` gives three short reset pulses and a final one.
   In simulation, a flop is reset only by the falling edge of reset or by a clock edge,
   and it starts with a random value.
   Most peripheral clocks are off at this point, and some resets come from other flops,
   so one pulse does not reach every flop.
   Until this is over, the interfaces stay in reset and the checks inside the DUT are silent.
3. The scoreboard starts. On each rising edge of the system clock,
   it looks at the APB, L2 and event interfaces, and at what the UART and I2C interfaces decoded.
   The QSPI pins are the exception: `udma_spi_if` checks them itself.
4. The test's `run` task runs. Most tests start with `env.enable_clocks`,
   and end with `env.wait_idle`, which waits until all predictions have been met.
5. `final_checks` runs, and then the simulation ends.

### After a failure

One failure should give one error, not a hundred. So for the QSPI and the I2C,
the first unexpected activity on the pins marks the port as failed:

- The rest of that command list is ignored.
- The environment resets the peripheral and restarts the model, in `qspi_recover` and `i2c_recover`,
  and the scoreboard forgets its predictions for that port.
- The next command list gets a fresh start.

The same happens if the pins are silent for 5 ms before the commands are finished,
because the peripheral has then hung.

### How a simulation ends

`udma_env::terminate` is the only place that calls `$finish`.
It prints the reason, then the report with `TEST_PASS` or `TEST_FAIL`. It is called when:

- the test has finished, and so have the checks at the end of the test
- `max_errors` errors have been reported. The default is 5
- the simulated time reaches `max_time`. The default is 2 s, and this counts as an error

A test can change either limit at the start of its `run` task, for example:

```systemverilog
env.max_errors = 20;
```

After an early end, the checks at the end of the test do not run,
because they would mostly report what the test had no time to finish.

## Extending the testbench

### Rules

- **The User Manual (`docs/doc-src`) is the reference**, not the RTL.
  Do not test what it calls UNDEFINED.
  The scoreboard reports an error if a test uses some of these, such as a channel setup in a loop.
- Report every error with `tb_error`, or `check_eq`, which calls it. Do this in the interfaces too,
  so that the error counts towards `max_errors` and fails the test.
  Checks inside the DUT use `dut_error`, which ignores errors before the end of reset.
- Where the RTL is known to differ from the manual, use `check_known`:
  see "Known issues" in the [README](README.md#known-issues).
- Put a check in the scoreboard or an interface if you can, so that every test has it.

### Adding a test

1. Write a class that extends `udma_test_base` in a new file in `rtl/udma/tests`.
   Its `run` task starts the activity through `env`:

   ```systemverilog
   class my_test extends udma_test_base;
     task run();
       env.enable_clocks();
       env.uart_setup(0, 115200, 8, 1'b0, 1'b0, 32'h0);
       env.uart_tx(0, udma_env::random_bytes(20), 0);
       env.wait_idle(1000000);
     endtask
   endclass
   ```

2. Include the file in `udma_tests_pkg.sv`, and add the class to `create_test`.
3. Add the name to `TESTS` in the `Makefile`, so that `make ci` runs it,
   and to the table of tests in the README.
4. If the test needs its own clock periods, set them in the `main` block of `udma_tb_top.sv`.

### Adding a feature of a peripheral

1. Extend the prediction in the scoreboard, for example `predict_qspi_command` for a new QSPI command.
   The scoreboard reports an error for a command that it does not know.
2. If the pins do something new, extend the interface.
3. Add a helper to `udma_env` if more than one test will use it.
4. Add bins to `udma_coverage.svh`, settings to `random_test`,
   and a mutant: see "Mutants" in the [README](README.md#mutants).

### Adding a peripheral

SDIO and Camera still need this. I2C is the simplest complete example.

1. Write an interface that plays the device at the other end, and decodes the pins into a queue.
   Connect it in `udma_tb_top.sv`, and add its handle to `udma_env` and `udma_scoreboard`.
2. In the scoreboard, create a `udma_channel` for each DMA channel in `new`,
   and add it to the `channels` queue.
   The L2 addresses and the channel events are then checked without more code.
3. Start those channels in `on_apb_write`, and predict their effect in `start_buffer`.
   Add the peripheral's lines to `event_e`,
   and extend `event_of`, `event_name` and `sample_event`, which now stop at the I2C lines.
4. Compare the decoded pin activity in `check_pins`,
   and report what is left over in `is_idle`.
5. Add tasks to `udma_env` that run a transfer, and recover from a failure.
6. Add a fault to `set_fault` and to `FAULTS` in the `Makefile`,
   to show that the new checks work.
