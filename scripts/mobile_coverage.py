#!/usr/bin/env python3
"""Report Dart line coverage across Flutter unit, widget and device LCOV files."""

import argparse
from collections import defaultdict
from pathlib import Path


def load_report(path):
    """Deduplicate lines within each report, including repeated isolates."""
    source = None
    lines = defaultdict(set)
    hits = defaultdict(set)
    for record in path.read_text(encoding="utf-8").splitlines():
        if record.startswith("SF:"):
            source = record[3:]
        elif record == "end_of_record":
            source = None
        elif record.startswith("DA:") and source and source.startswith("lib/"):
            number, count, *_ = record[3:].split(",")
            lines[source].add(int(number))
            if int(count) > 0:
                hits[source].add(int(number))
    if not lines:
        raise ValueError(f"{path} has no Flutter lib/ line records")
    return lines, hits


def summary(covered, total):
    return f"{covered:>5} / {total:>5}  {covered / total:>7.2%}"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reports", nargs="+", type=Path,
                        help="LCOV files from the same app revision, with lib/ source paths")
    args = parser.parse_args()
    all_lines = defaultdict(set)
    all_hits = defaultdict(set)
    for path in args.reports:
        try:
            lines, hits = load_report(path)
        except (OSError, ValueError) as error:
            parser.error(str(error))
        for source in lines:
            all_lines[source].update(lines[source])
            all_hits[source].update(hits[source])
        print(summary(sum(map(len, hits.values())), sum(map(len, lines.values()))), path)
    print("\nDart files by number of uncovered lines")
    for source in sorted(all_lines, key=lambda s: (len(all_hits[s]) - len(all_lines[s]), s)):
        print(summary(len(all_hits[source]), len(all_lines[source])), source)
    print(summary(sum(map(len, all_hits.values())), sum(map(len, all_lines.values()))), "Combined")


if __name__ == "__main__":
    main()
