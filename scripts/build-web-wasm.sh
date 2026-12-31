#!/usr/bin/env bash
#
# Builds the engine and its test probe for the demo pages served from web/.
# (web/live builds its own copy in scripts/sync-assets.mjs.)

set -eu

repo_dir="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
build_dir="$repo_dir/_build/wasm-gc/release/build/dowdiness/moondsp-browser"
web_dir="$repo_dir/web"

(cd "$repo_dir" && moon build browser browser/probes --target wasm-gc --release)

cp "$build_dir/moondsp-browser.wasm" "$web_dir/moonbit_dsp.wasm"
cp "$build_dir/probes/probes.wasm" "$web_dir/moonbit_dsp_test.wasm"
