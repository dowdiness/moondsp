#!/usr/bin/env bash
# From the root on Linux/glibc. Keep raw traces and generated C/WAT outside Git.
set -euo pipefail
here=scripts/bench-composition
home=${MOON_HOME:-$HOME/.moon}
mkdir -p .codex-runtime
out=$(mktemp -d "$PWD/.codex-runtime/composition.XXXXXXXX")
echo "Results in $out"
work=$(mktemp -d "$out/module.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cp -R moon.mod dsp pitch trig "$work/"
ln -s "$(realpath .mooncakes)" "$work/.mooncakes"
mkdir "$work/probe"
cat > "$work/probe/moon.pkg" <<'PKG'
import {
  "dowdiness/moondsp/dsp",
  "moonbitlang/core/float",
  "moonbitlang/core/math",
}
pkgtype(kind: "foreign_library")
PKG
cp dsp/candidate_stages_test.mbt "$work/probe/stages.mbt"
mode=${1:-stages}
template="$here/main.mbt.in"
parameter=STAGE_TYPE
warnings=-1-9
case "$mode" in
  stages) paths="$here/paths.txt" ;;
  meters)
    paths="$here/meters.txt"
    cp dsp/control_meter_test.mbt "$work/probe/control.mbt"
    ;;
  duet)
    paths="$here/duet.txt"
    template="$here/duet.mbt.in"
    parameter=STRONG_COUPLING
    # Only BothWays is constructed in this standalone release probe.
    warnings=-1-6-7-9
    for name in control_meter pm_drum duet; do
      cp "dsp/${name}_test.mbt" "$work/probe/$name.mbt"
    done
    ;;
  *) echo "expected stages, meters or duet" >&2; exit 2 ;;
esac
sed '/^int main(/,$d' scripts/bench-stereo/native.c > "$work/bench.h"
ccflags=(-O3 -ffp-contract=off -fwrapv -fno-strict-aliasing -I"$home/include" -I"$work")
if [[ $mode == duet ]]; then
  ccflags+=(-DDUET)
fi
{
  git rev-parse HEAD
  uname -srm
  grep -m1 'model name' /proc/cpuinfo
  grep 'Cpus_allowed_list' /proc/self/status
  NEW_MOON_MOD=0 moon version --all
  node -v
  cc --version
  moon-wasm-opt --version
  sha256sum "$work"/probe/*.mbt "$here"/*
} > "$out/environment.txt"
while IFS='|' read -r key type value; do
  d=$out/$key
  trap 'tail -40 "$d/build.log" >&2' ERR
  mkdir "$d"
  sed -e "s/$parameter/$type/g" -e "s/STAGE_VALUE/$value/g" "$template" > "$work/probe/main.mbt"
  cp "$work/probe/main.mbt" "$d/"
  echo "Building $key"
  # Each size measurement links a single path. Other stages are unused.
  {
    NEW_MOON_MOD=0 MOONBIT_NEW_NATIVE=0 moon -C "$work" build --release --warn-list="$warnings" --deny-warn --target native probe
    NEW_MOON_MOD=0 moon -C "$work" build --release --warn-list="$warnings" --deny-warn --target wasm-gc probe
    cp "$work/_build/native/release/build/probe/probe.c" "$d/"
    cp "$work/_build/wasm-gc/release/build/probe/probe.wasm" "$d/"
    moon-wasm-opt --all-features -S "$d/probe.wasm" -o "$d/plain.wat"
    python3 scripts/instrument-wasm-allocations.py "$d/plain.wat" "$d/count.wat"
    moon-wasm-opt --all-features "$d/count.wat" -o "$d/count.wasm"
    cc "${ccflags[@]}" -c "$d/probe.c" -o "$d/probe.o"
    link=(cc "${ccflags[@]}" "$here/native.c" "$d/probe.o"
      "$home"/lib/runtime/{runtime,backtrace,env,sync_io,utf}.c
      "$home"/lib/{libmoonbitrun,moonbit_simdutf,simdutf}.o "$home/lib/libbacktrace.a" -lm)
    "${link[@]}" -o "$d/native"
    "${link[@]}" -o "$d/count" -DCOUNT -Wl,--wrap=malloc,--wrap=free,--wrap=calloc,--wrap=realloc
    size "$d/probe.o" "$d/native"
  } > "$d/build.log" 2>&1
  trap - ERR
done < "$paths"
# A separate VM per batch. Reuse exactly the same release artifacts.
for batch in 1 2 3 4; do
  node --experimental-wasm-custom-descriptors "$here/run.mjs" "$out" "$batch" "$mode"
done
echo "Combined results in $out/summary.csv"
