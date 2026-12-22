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
"""List each distinct error of the failed runs once.

Usage: error_summary.py <test>.<seed>.log ...

Give it the logs of the failed runs. Two errors are the same if they differ only in numbers:
times, addresses, data and counts. Numbers that name something are kept: instance numbers that
are part of a name, such as the 0 in QSPI0, and event line numbers. A run that failed without
an error message, for example because the simulator stopped, is listed as such. The first
error of each run is listed first, then the others by the number of runs that reported them,
up to 20. Prints nothing if no log is given.
"""

import collections
import os
import re
import sys

# The testbench prints "[time] ERROR: ...", and the bus models "[time] ERROR <model>: ...".
ERROR = re.compile(r"^\[[^\]]*\] ERROR(?: (\w+))?: (.*)$")
SIMULATOR = re.compile(r"^%(Error|Fatal)")
HEX = re.compile(r"0x[0-9a-fA-F_]+")
NUMBER = re.compile(r"(?<!line )\b\d+\b")  # an event line number names the line
RUNS_SHOWN = 4
ERRORS_SHOWN = 20


def normalize(message):
    return NUMBER.sub("N", HEX.sub("0x?", message))


def errors_of(path):
    """The distinct errors of one log, in the order they first appear."""
    found = []
    with open(path, errors="replace") as log:
        for line in log:
            line = line.rstrip("\n")
            match = ERROR.match(line)
            if match:
                model, text = match.groups()
                message = normalize(f"{model}: {text}" if model else text)
            elif SIMULATOR.match(line):
                message = "simulator: " + normalize(line)
            else:
                continue
            if message not in found:
                found.append(message)
    return found or ["failed without an error message"]


def main(logs):
    runs = collections.OrderedDict()  # error -> runs that reported it
    first = collections.Counter()     # error -> runs in which it was the first error
    for path in logs:
        run = os.path.basename(path)[: -len(".log")] if path.endswith(".log") else path
        errors = errors_of(path)
        first[errors[0]] += 1
        for message in errors:
            runs.setdefault(message, []).append(run)
    if not runs:
        return
    # First errors before the others, then the errors of the most runs. sorted() keeps the
    # order of the log for equal keys.
    order = sorted(runs, key=lambda m: (first[m] == 0, -len(runs[m])))
    print(f"Distinct errors in the failed runs: {len(runs)}")
    for message in order[:ERRORS_SHOWN]:
        where = runs[message]
        shown = " ".join(where[:RUNS_SHOWN]) + (" ..." if len(where) > RUNS_SHOWN else "")
        mark = "*" if first[message] else " "
        print(f"{mark} {message}")
        print(f"    {len(where)} run{'s' if len(where) != 1 else ''}: {shown}")
    if len(order) > ERRORS_SHOWN:
        print(f"  ... and {len(order) - ERRORS_SHOWN} more; see the logs")
    print("* is the first error of at least one run.")
    print()


if __name__ == "__main__":
    main(sys.argv[1:])
