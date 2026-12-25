#!/usr/bin/env python3
"""Shard `moon test` packages evenly across CI jobs using `moon test --outline`."""

import argparse
import re
import subprocess
import sys
from collections import Counter


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", required=True, help="MoonBit target backend (e.g. js, native, wasm-gc)")
    parser.add_argument("--shard", type=int, required=True, help="1-based shard index")
    parser.add_argument("--shards", type=int, required=True, help="Total number of shards")
    parser.add_argument("--exclude", action="append", default=[], help="Package FQN to exclude from sharding")
    parser.add_argument("--dry-run", action="store_true", help="Print selected packages without running tests")
    args, extra = parser.parse_known_args()

    if args.shards < 1 or not (1 <= args.shard <= args.shards):
        parser.error(f"--shard must be between 1 and {args.shards}, got {args.shard}")

    outline_cmd = ["moon", "test", "--target", args.target, "--outline", *extra]
    outline = subprocess.check_output(outline_cmd, text=True)

    excluded = set(args.exclude)
    counts: Counter[str] = Counter()
    for line in outline.splitlines():
        m = re.match(r"^\s*\d+\.\s+(\S+)\s+", line)
        if m and m.group(1) not in excluded:
            counts[m.group(1)] += 1

    if not counts:
        print(f"No tests found in outline for target {args.target}", file=sys.stderr)
        return 1

    buckets: list[list[str]] = [[] for _ in range(args.shards)]
    totals = [0] * args.shards
    for pkg, n in sorted(counts.items(), key=lambda kv: (-kv[1], kv[0])):
        idx = min(range(args.shards), key=lambda i: totals[i])
        buckets[idx].append(pkg)
        totals[idx] += n

    selected = sorted(buckets[args.shard - 1])
    selected_tests = totals[args.shard - 1]
    print(
        f"[shard {args.shard}/{args.shards}] target={args.target}: "
        f"{len(selected)}/{len(counts)} packages, {selected_tests}/{sum(counts.values())} tests",
        flush=True,
    )
    if args.dry_run:
        for pkg in selected:
            print(f"  {counts[pkg]:4d}  {pkg}")
        return 0

    if not selected:
        return 0

    cmd = ["moon", "test", "--target", args.target]
    for pkg in selected:
        cmd.extend(["-p", pkg])
    cmd.extend(extra)
    return subprocess.call(cmd)


if __name__ == "__main__":
    raise SystemExit(main())
