#!/usr/bin/env bash
# MOON_CC_WRAPPER for CI native release builds:
# - Optionally replaces -O2/-O3/-Os/-Ofast with MOON_CI_CC_OPT (e.g. -O1) to cut
#   C compilation time while keeping moonc --release optimizations.
# - Wraps with ccache when available.
set -euo pipefail

opt="${MOON_CI_CC_OPT:-}"
args=()
replaced=0
for arg in "$@"; do
  case "$arg" in
    -O2|-O3|-Os|-Ofast)
      if [[ -n "$opt" ]]; then
        if [[ "$replaced" -eq 0 ]]; then
          args+=("$opt")
          replaced=1
        fi
      else
        args+=("$arg")
      fi
      ;;
    *)
      args+=("$arg")
      ;;
  esac
done

if command -v ccache >/dev/null 2>&1; then
  exec ccache "${args[@]}"
fi
exec "${args[@]}"
