#!/usr/bin/env bash
#
# Measures heap allocations (mi_malloc/malloc/calloc/realloc/moonbit_malloc) in
# Native release builds of scripts/player_allocations after preparation and
# warm-up, with signal/onset/voice observation both off and on. Requires zero
# steady-state heap allocations in the measured audio path and reports setup
# allocations separately.

set -euo pipefail

blocks="${1:-1000}"
moon_home="$(dirname "$(dirname "$(readlink -f "$(which moon)")")")"

moon build scripts/player_allocations --target native --release --quiet >/dev/null

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

cc -O2 -I"$moon_home/include" \
  scripts/player_allocations/native.c \
  _build/native/release/build/scripts/player_allocations/player_allocations.a \
  "$moon_home/lib/libbacktrace.a" \
  -Wl,--wrap=malloc,--wrap=calloc,--wrap=realloc,--wrap=mi_malloc,--wrap=mi_calloc,--wrap=mi_realloc,--wrap=moonbit_malloc,--wrap=moonbit_malloc_array \
  -lm -lpthread -ldl \
  -o "$work/player_allocations_native"

"$work/player_allocations_native" "$blocks"
