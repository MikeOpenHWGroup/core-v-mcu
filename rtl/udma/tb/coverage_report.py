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
"""Report coverage of the uDMA RTL from the data files of one or more simulations.

Usage: coverage_report.py <repository root> <output directory> <test>.<seed>.dat ...

It prints a summary, and writes the details to two files in the output directory:
  unreached.txt   RTL lines and branches that no run reached
  functional.txt  every functional coverage bin, with its number of hits

Only the RTL counts towards code coverage. The testbench, the tests and the flash model are left
out. Code that is never built, such as a generate block whose condition is false, is not counted.
"""

import collections
import os
import re
import sys

EXCLUDED = ("rtl/udma/tb/", "rtl/udma/tests/", "tb/")
GROUPS = (
    ("uDMA subsystem and core", ("rtl/core-v-mcu/udma_subsystem/", "rtl/udma/udma_core/")),
    ("UART", ("rtl/udma/udma_uart/",)),
    ("QSPI", ("rtl/udma/udma_qspi/",)),
    ("I2C", ("rtl/udma/udma_i2c/",)),
    ("SDIO, camera and filter (register tests only)",
     ("rtl/udma/udma_sdio/", "rtl/udma/udma_camera/", "rtl/udma/udma_filter/")),
    ("Shared library cells", ("rtl/logint_dc_fifo_xbar/", "rtl/vendor/")),
    ("Other RTL", ("",)),
)


def read_points(path):
    """Yield (fields, count) for each point in a Verilator coverage file.

    A point is a line "C '<fields>' <count>". Each field is \\x01<key>\\x02<value>.
    """
    with open(path, encoding="utf-8", errors="replace") as dat:
        for line in dat:
            if line.startswith("C '"):
                text, count = line[3:].rsplit("' ", 1)
                fields = dict(f.split("\x02", 1) for f in text.split("\x01") if f)
                yield fields, int(count)


def expand(ranges):
    """Turn "3-5,9" into the line numbers 3, 4, 5 and 9."""
    for part in filter(None, ranges.split(",")):
        first, _, last = part.partition("-")
        yield from range(int(first), int(last or first) + 1)


class Coverage:
    """Hits per line, branch and bin. Instances and parameter variants of a module are merged."""

    def __init__(self):
        self.lines = collections.Counter()     # (file, line)
        self.branches = collections.Counter()  # (file, line, column, kind)
        self.bins = collections.Counter()      # (group, point, bin)

    def add(self, root, path):
        if not os.path.exists(path) or not os.path.getsize(path):
            print(f"NOTE: {path} is missing or empty, so that run is not included\n")
            return
        for fields, count in read_points(path):
            if fields["t"] == "covergroup":
                self.add_bin(fields, count)
                continue
            name = os.path.relpath(os.path.join(root, fields["f"]), root)
            if name.startswith(("..",) + EXCLUDED):
                continue
            # Adding the point's own line counts an "if" line as run whichever way it went.
            number = int(fields["l"])
            for covered in {number, *expand(fields.get("S", ""))}:
                self.lines[name, covered] += count
            if fields["t"] == "branch":
                self.branches[name, number, int(fields["n"]), fields["o"]] += count

    def add_bin(self, fields, count):
        if "Bt" in fields:  # ignored, illegal and default bins do not count
            return
        group = fields["page"].rsplit("::", 1)[1]
        point = fields["h"].split("::" + group + ".", 1)[1].split(".", 1)[0]
        name = re.sub(r"auto\[(\w+)\]", r"\1", fields["B"]).strip("<>").replace(",", ", ")
        self.bins[group, point, name] += count

    def drop_generate_loops(self, root):
        """Verilator counts a generate loop with no iterations as a line, but it never runs."""
        for name in {name for name, _ in self.lines}:
            with open(os.path.join(root, name), encoding="utf-8", errors="replace") as source:
                for number, text in enumerate(source, 1):
                    if "genvar" in text:
                        self.lines.pop((name, number), None)

    def reached(self):
        points = (self.lines, self.branches, self.bins)
        return {key for counter in points for key, count in counter.items() if count}


def ratio(counts):
    """Format the hits in a list of counts."""
    if not counts:
        return "       -        "
    hit = sum(1 for c in counts if c)
    return f"{100 * hit / len(counts):5.1f}% {f'{hit}/{len(counts)}':>9}"


def group_of(name):
    return next(title for title, prefixes in GROUPS if name.startswith(prefixes))


def report_code(cov):
    files = collections.defaultdict(lambda: ([], []))
    for (name, *_), count in cov.lines.items():
        files[name][0].append(count)
    for (name, *_), count in cov.branches.items():
        files[name][1].append(count)
    print("Code coverage of the RTL")
    print(f"  {'':46}{'lines':>16}  {'branches':>16}")
    for title, _ in GROUPS:
        names = sorted(n for n in files if group_of(n) == title)
        if not names:
            continue
        lines = [c for n in names for c in files[n][0]]
        branches = [c for n in names for c in files[n][1]]
        print(f"  {title:46}{ratio(lines)}  {ratio(branches)}")
        for name in names:
            name_lines, name_branches = files[name]
            print(f"    {os.path.basename(name):44}{ratio(name_lines)}  {ratio(name_branches)}")
    print()


def report_functional(cov):
    groups = collections.defaultdict(lambda: collections.defaultdict(list))
    for (group, point, name), count in cov.bins.items():
        groups[group][point].append((name, count))
    print("Functional coverage of the User Manual's features")
    print(f"  {'':46}{'bins':>16}")
    for group, points in sorted(groups.items()):
        print(f"  {group:46}{ratio([c for bins in points.values() for _, c in bins])}")
    print(f"  {'total':46}{ratio(list(cov.bins.values()))}")
    print()
    print("Features not used (combinations are only in functional.txt)")
    for group, points in sorted(groups.items()):
        for point, bins in points.items():
            empty = [name for name, count in bins if not count]
            if empty and point.startswith("cp_"):
                what = "all" if len(empty) == len(bins) else ", ".join(empty)
                print(f"  {group + '.' + point:38}{what}")
    print()


def report_uart(cov):
    """Show which combinations of baud rate, parity and stop bits were run."""
    bins = {name: count for (_, point, name), count in cov.bins.items()
            if point == "x_combination"}
    if not bins:
        return
    rows = collections.defaultdict(dict)
    for name, count in bins.items():
        baud, parity, stop = name.split(", ")
        rows[int(baud.removeprefix("baud_"))][parity, stop] = count
    columns = [(p, s) for p in ("off", "on") for s in ("one", "two")]
    print("UART combinations run (number of times the UART was set up with each)")
    print(f"  {'parity':>8}" + "".join(f"{p:>8}" for p, _ in columns))
    print(f"{'stop bits':>10}" + "".join(f"{s:>8}" for _, s in columns))
    for baud, counts in sorted(rows.items()):
        print(f"  {baud:8}" + "".join(f"{counts[c] or '-':>8}" for c in columns))
    print(f"  {sum(1 for c in bins.values() if c)} of {len(bins)} combinations")
    print()


def report_runs(root, paths):
    """Show what each further seed of a test reaches that the seeds before it did not."""
    tests = collections.defaultdict(list)
    for path in paths:
        test, seed, _ = os.path.basename(path).rsplit(".", 2)
        one = Coverage()
        one.add(root, path)
        tests[test].append((seed, one.reached()))
    print("What each run adds: lines, branches and bins")
    for test, runs in tests.items():
        seen = set()
        parts = []
        for seed, points in runs:
            parts.append(f"seed {seed}: {'+' if seen else ''}{len(points - seen)}")
            seen |= points
        others = set().union(*(p for t, r in tests.items() if t != test for _, p in r))
        print(f"  {test:17}{', '.join(parts)}; {len(seen - others)} reached by no other test")
    print()


def write_details(cov, root, out):
    """Write the two detail files. Branches on an unreached line are not repeated."""
    missed = collections.defaultdict(dict)
    for (name, number), count in cov.lines.items():
        if not count:
            missed[name][number] = "line"
    for (name, number, _, kind), count in sorted(cov.branches.items()):
        if not count and missed[name].get(number) != "line":
            missed[name].setdefault(number, []).append(kind)
    with open(os.path.join(out, "unreached.txt"), "w", encoding="utf-8") as txt:
        txt.write("RTL that no run reached. \"line\" means that the line never ran. Otherwise the\n"
                  "line ran, but never took the branch named: \"else\" can be an \"if\" whose\n"
                  "condition was always true.\n")
        for title, _ in GROUPS:
            for name in sorted(n for n in missed if missed[n] and group_of(n) == title):
                with open(os.path.join(root, name), encoding="utf-8", errors="replace") as source:
                    text = source.read().split("\n")
                txt.write(f"\n{title}: {name}\n")
                for number, kinds in sorted(missed[name].items()):
                    kind = kinds if kinds == "line" else "/".join(sorted(set(kinds)))
                    txt.write(f"{number:6} {kind:8} {text[number - 1].expandtabs(4)}\n")
    with open(os.path.join(out, "functional.txt"), "w", encoding="utf-8") as txt:
        txt.write("Hits for each functional coverage bin, summed over all runs.\n")
        previous = None
        for (group, point, name), count in cov.bins.items():
            if (group, point) != previous:
                txt.write(f"\n{group}.{point}\n")
                previous = (group, point)
            txt.write(f"{count:10}  {name}\n")


def main():
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    root, out, paths = os.path.abspath(sys.argv[1]), sys.argv[2], sys.argv[3:]
    cov = Coverage()
    for path in paths:
        cov.add(root, path)
    if not cov.lines:
        sys.exit("No coverage data")
    cov.drop_generate_loops(root)
    report_code(cov)
    report_functional(cov)
    report_uart(cov)
    report_runs(root, [p for p in paths if os.path.exists(p) and os.path.getsize(p)])
    write_details(cov, root, out)
    print(f"Details: {out}/unreached.txt and {out}/functional.txt")


if __name__ == "__main__":
    main()
