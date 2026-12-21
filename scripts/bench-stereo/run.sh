#!/usr/bin/env bash
# From the repo root: bash scripts/bench-stereo/run.sh [mono|stereo] [source tree]
# Linux/glibc, GNU ld, MoonBit with moon-wasm-opt, Node 26. The optional
# source tree can be a git archive with .mooncakes symlinked from this checkout.
set -euo pipefail
mode=${1:-mono}
src=${2:-.}
here=$(dirname "$0")
home=${MOON_HOME:-$HOME/.moon}
mkdir -p .amp/in/orb-backup
work=$(mktemp -d "$PWD/.amp/in/orb-backup/bench.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
# Keep generated sources out of the real module, including on the mono baseline.
tar -C "$src" -cf - moon.mod moon.pkg moondsp.mbt control dsp engine graph identity \
  mini pattern pitch player scheduler score song time transport trig voice harmony | tar -C "$work" -xf -
ln -s "$(realpath "$src/.mooncakes")" "$work/.mooncakes"
mkdir "$work/probe"
cp "$here/moon.pkg.in" "$work/probe/moon.pkg"
case "$mode" in
  baseline) python3 -c '
import sys
s = open(sys.argv[1]).read()
s = s.replace("max_frames=FrameCount(262144)", "max_samples_per_entry=size")
s = s.replace("capacity=ScalarCount(size)", "total_sample_capacity=size")
s = s.replace(
    """    envelope: @player.Envelope(
      attack=0.001,
      decay=0.01,
      sustain=1.0,
      release=0.1,
    ),
    lowpass: @player.Filter(cutoff_hz=18000.0),""",
    """    attack: 0.001,
    decay: 0.01,
    sustain: 1.0,
    release: 0.1,
    lowpass_cutoff_hz: 18000.0,
    lowpass_q: 0.707,""",
)
open(sys.argv[2], "w").write(s)
' "$here/main.mbt.in" "$work/probe/main.mbt" ;;
  mono) sed 's/store.register(/store.register(layout=Mono, /' "$here/main.mbt.in" > "$work/probe/main.mbt" ;;
  stereo) sed 's/CHANNELS : Int32 = 1/CHANNELS : Int32 = 2/;s/store.register(/store.register(layout=Stereo, /' \
    "$here/main.mbt.in" > "$work/probe/main.mbt" ;;
  *) echo 'expected baseline, mono or stereo' >&2; exit 2 ;;
esac
NEW_MOON_MOD=0 MOONBIT_NEW_NATIVE=0 moon -C "$work" build --release --target native probe >&2
NEW_MOON_MOD=0 moon -C "$work" build --release --target wasm-gc probe >&2
wasm="$work/_build/wasm-gc/release/build/probe/probe.wasm"
moon-wasm-opt --all-features -S "$wasm" -o "$work/plain.wat"
python3 "$src/scripts/instrument-wasm-allocations.py" "$work/plain.wat" "$work/count.wat" >&2
moon-wasm-opt --all-features "$work/count.wat" -o "$work/count.wasm"
cc -O3 -fwrapv -fno-strict-aliasing -I"$home/include" -c -o "$work/probe.o" \
  "$work/_build/native/release/build/probe/probe.c"
link=(cc -O3 -fwrapv -fno-strict-aliasing -I"$home/include" "$here/native.c" "$work/probe.o"
  "$home"/lib/runtime/{runtime,backtrace,env,sync_io,utf}.c
  "$home"/lib/{libmoonbitrun,moonbit_simdutf,simdutf}.o "$home/lib/libbacktrace.a" -lm)
"${link[@]}" -o "$work/native"
"${link[@]}" -o "$work/count" -DCOUNT -Wl,--wrap=malloc,--wrap=free,--wrap=calloc,--wrap=realloc
node --experimental-wasm-custom-descriptors "$here/run.mjs" "$mode" "$work" "$wasm"
