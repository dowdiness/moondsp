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
    args, extra = parser.parse_known_args()

    if args.shards < 1 or not (1 <= args.shard <= args.shards):
        parser.error(f"--shard must be between 1 and {args.shards}, got {args.shard}")

    if args.shards == 1:
        return subprocess.call(["moon", "test", "--target", args.target, *extra])

    outline = subprocess.check_output(
        ["moon", "test", "--target", args.target, "--outline", *extra],
        text=True,
    )

    counts: Counter[str] = Counter()
    for line in outline.splitlines():
        m = re.match(r"^\s*\d+\.\s+(\S+)\s+", line)
        if m:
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
    print(
        f"[shard {args.shard}/{args.shards}] target={args.target}: "
        f"{len(selected)}/{len(counts)} packages, {totals[args.shard - 1]}/{sum(counts.values())} tests",
        flush=True,
    )

    cmd = ["moon", "test", "--target", args.target]
    for pkg in selected:
        cmd.extend(["-p", pkg])
    cmd.extend(extra)
    return subprocess.call(cmd)


if __name__ == "__main__":
    raise SystemExit(main())
