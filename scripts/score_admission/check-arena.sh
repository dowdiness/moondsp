#!/usr/bin/env bash
set -euo pipefail
export NEW_MOON_MOD=0
mkdir -p .amp/in/orb-backup
work=$(mktemp -d "$PWD/.amp/in/orb-backup/score-arena.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
moon build scripts/score_arena --target wasm-gc --release
moon build browser_authoring --target js --release
cp _build/js/release/build/browser_authoring/browser_authoring.js "$work/compiler.mjs"
wasm=_build/wasm-gc/release/build/scripts/score_arena/score_arena.wasm
moon-wasm-opt --all-features web/score-reader.wat -o "$work/reader.wasm"
moon-wasm-opt --all-features -S "$wasm" -o "$work/original.wat"
python3 scripts/instrument-wasm-allocations.py "$work/original.wat" "$work/count.wat"
moon-wasm-opt --all-features "$work/count.wat" -o "$work/count.wasm"
node --experimental-wasm-custom-descriptors scripts/score_admission/arena.mjs "$work" "$wasm"
