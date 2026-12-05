#!/usr/bin/env python3
"""Parse numeric references from native macOS diagnostic commands."""

import argparse
import math
import re
import statistics
import sys


def cpu(text, samples):
    values = [
        float(user) + float(system)
        for user, system in re.findall(r"^CPU usage:\s+([\d.]+)% user,\s+([\d.]+)% sys", text, re.M)
    ]
    if len(values) < samples:
        raise ValueError(f"expected at least {samples} CPU usage samples")
    return statistics.mean(values[-samples:])


def used_memory(text):
    size = re.search(r"page size of (\d+) bytes", text)
    pages = dict(re.findall(r"^(Pages (?:active|wired down|occupied by compressor)):\s+(\d+)\.", text, re.M))
    if not size or len(pages) != 3:
        raise ValueError("missing VM page size or required page count")
    return int(size[1]) * sum(int(count) for count in pages.values())


def disk(text, column):
    for line in text.splitlines():
        fields = line.split()
        if fields and fields[-1] == "/" and len(fields) >= 9:
            return int(fields[column]) * 1024
    raise ValueError("missing filesystem mounted on /")


def network_rates(text, seconds, direction):
    snapshots = []
    column = "Ibytes" if direction == "down" else "Obytes"
    for line in text.splitlines():
        fields = line.split()
        if not fields:
            continue
        if fields[0] == "Name":
            index = fields.index(column)
            snapshots.append({})
        elif snapshots and re.fullmatch(r"en\d+", fields[0]) and len(fields) > index and fields[2].startswith("<Link#"):
            snapshots[-1][fields[0]] = int(fields[index])
    if len(snapshots) != 2:
        raise ValueError("expected two netstat snapshots")
    before, after = snapshots
    comparable = before.keys() & after.keys()
    if not comparable:
        raise ValueError("no en interfaces present in both netstat snapshots")
    return sum(max(0, after[name] - before[name]) for name in comparable) / seconds


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("top-cpu", "vm-used", "df-free", "df-total", "netstat-rates"))
    parser.add_argument("input", nargs="?", type=argparse.FileType(), default=sys.stdin)
    parser.add_argument("--samples", type=int, default=1)
    parser.add_argument("--seconds", type=float, default=10)
    parser.add_argument("--direction", choices=("down", "up"), default="down")
    args = parser.parse_intermixed_args()
    if args.samples <= 0 or args.seconds <= 0 or not math.isfinite(args.seconds):
        parser.error("samples and elapsed seconds must be positive")
    parsers = {
        "top-cpu": lambda text: cpu(text, args.samples),
        "vm-used": used_memory,
        "df-free": lambda text: disk(text, 3),
        "df-total": lambda text: disk(text, 1),
        "netstat-rates": lambda text: network_rates(text, args.seconds, args.direction),
    }
    try:
        print(parsers[args.command](args.input.read()))
    except (ValueError, OSError) as error:
        parser.exit(1, f"{args.command}: {error}\n")


if __name__ == "__main__":
    main()
