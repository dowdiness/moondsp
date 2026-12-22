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
stimulus=trial_input
parameter=STAGE_TYPE
warnings=-1-9
frames=262144
case "$mode" in
  stages) paths="$here/paths.txt" ;;
  derived)
    paths="$here/derived.txt"
    # Each release probe constructs a single path of the four.
    warnings=-1-6-7-9
    cp dsp/pm_drum_test.mbt "$work/probe/pm_drum.mbt"
    cp dsp/derived_temporal_test.mbt "$work/probe/derived.mbt"
    cp "$here/derived.mbt.in" "$work/probe/struck.mbt"
    # Its phase reads call the sine without an Oscillator.
    sed -i 's|"dowdiness/moondsp/dsp",|&\n  "dowdiness/moondsp/trig",|' "$work/probe/moon.pkg"
    ;;
  meters|detectors|stereo)
    paths="$here/$mode.txt"
    cp dsp/control_meter_test.mbt "$work/probe/control.mbt"
    cp dsp/control_ramp_test.mbt "$work/probe/control_ramp.mbt"
    if [[ $mode == detectors ]]; then
      stimulus=impulse_train
      cp dsp/attack_detector_test.mbt "$work/probe/detector.mbt"
      cp "$here/detectors.mbt.in" "$work/probe/train.mbt"
    elif [[ $mode == stereo ]]; then
      cp dsp/return_meter_test.mbt "$work/probe/meter.mbt"
      cp "$here/stereo.mbt.in" "$work/probe/trial.mbt"
    fi
    ;;
  duet|attack|music|return)
    frames=576000
    paths="$here/$mode.txt"
    # Each standalone release probe constructs a single route.
    warnings=-1-6-7-9
    for name in control_meter pm_drum duet; do
      cp "dsp/${name}_test.mbt" "$work/probe/$name.mbt"
    done
    if [[ $mode == duet ]]; then
      template="$here/duet.mbt.in"
      parameter=STRONG_COUPLING
    else
      if [[ $mode == music ]]; then frames=768000; fi
      template="$here/attack.mbt.in"
      if [[ $mode == return ]]; then
        frames=96000
        template="$here/return.mbt.in"
        for name in return_meter return_clock return_instrument return_scores; do
          cp "dsp/${name}_test.mbt" "$work/probe/$name.mbt"
        done
      fi
      parameter=INSTRUMENT
      for name in duet_voices attack_detector attack_feedback attack_scores; do
        cp "dsp/${name}_test.mbt" "$work/probe/$name.mbt"
      done
    fi
    ;;
  *) echo "expected stages, derived, meters, detectors, stereo, duet, attack, music or return" >&2; exit 2 ;;
esac
sed '/^int main(/,$d' scripts/bench-stereo/native.c > "$work/bench.h"
ccflags=(-O3 -ffp-contract=off -fwrapv -fno-strict-aliasing -I"$home/include" -I"$work")
ccflags+=(-DBENCH_FRAMES="$frames")
if [[ $mode == return ]]; then ccflags+=(-DOUTPUT_CHANNELS=2); fi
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
  sed -e "s/$parameter/$type/g" -e "s/STAGE_VALUE/$value/g" -e "s/BENCH_FRAMES/$frames/g" \
    -e "s/TRIAL_INPUT/$stimulus/g" "$template" > "$work/probe/main.mbt"
  cp "$work/probe/main.mbt" "$d/"
  echo "Building $key"
  # Each size measurement links a single path. Other stages are unused.
  {
    NEW_MOON_MOD=0 MOONBIT_NEW_NATIVE=0 moon -C "$work" build --release --warn-list="$warnings" --deny-warn --target native probe
    NEW_MOON_MOD=0 moon -C "$work" build --release --warn-list="$warnings" --deny-warn --target wasm-gc probe
    if [[ $mode =~ ^(detectors|stereo|attack|music|return)$ ]]; then
      NEW_MOON_MOD=0 moon -C "$work" build --release --warn-list="$warnings" --deny-warn --target js probe
      cp "$work/_build/js/release/build/probe/probe.js" "$d/probe.mjs"
    fi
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
if [[ $mode == return || $mode == stereo ]]; then
  node --experimental-wasm-custom-descriptors "$here/prepare.mjs" "$out" "$paths"
fi
# A separate VM per batch. Reuse exactly the same release artifacts.
for batch in 1 2 3 4; do
  node --experimental-wasm-custom-descriptors "$here/run.mjs" "$out" "$batch" "$mode" "$frames" "$paths"
done
echo "Combined results in $out/summary.csv"
