#!/usr/bin/env bash
# MOON_CC_WRAPPER for CI native --release builds: lowers C opt level to -O1
# (keeping moonc --release optimizations) and wraps with ccache.
set -euo pipefail

args=()
for arg in "$@"; do
  case "$arg" in
    -O2|-O3|-Os|-Ofast) args+=(-O1) ;;
    *) args+=("$arg") ;;
  esac
done
exec ccache "${args[@]}"
