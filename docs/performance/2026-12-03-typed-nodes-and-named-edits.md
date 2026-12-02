# Typed nodes, name-native edits and parsed domains (#349 step 7)

Date: 2026-12-03. Base: `refactor/bound-template` (#359). Change: `refactor/typed-nodes`.
`moon bench -p dowdiness/moondsp/graph --target wasm-gc --release`, two runs each, best of two (µs).

| Benchmark | Base | Change | Ratio |
|---|---:|---:|---:|
| compile/minimal_voice | 1.870 | 2.110 | 1.13 |
| compile/full_voice | 8.930 | 9.840 | 1.10 |
| compile/stereo_chain | 14.240 | 14.940 | 1.05 |
| topology/replace_node/64 | 11.890 | 14.580 | 1.23 |
| topology/replace_node/256 | 36.790 | 41.110 | 1.12 |
| external_authoring/replace_node/large_130_nodes | 5.800 | 0.451 | 0.08 |
| external_authoring/reconnect_edge/large_130_nodes | 6.480 | 1.690 | 0.26 |
| external_authoring/remove_node/large_130_nodes | 9.140 | 4.860 | 0.53 |
| external_authoring_diagnostics/large_130_nodes | 0.859 | 1.600 | 1.86 |
| process/fm_voice/128 | 6.270 | 6.680 | 1.07 |
| process/full_voice/128 | 5.500 | 5.000 | 0.91 |
| process/stereo_chain/128 | 9.550 | 9.420 | 0.99 |
| hotswap/full_voice/128 | 13.200 | 13.350 | 1.01 |

- Document edits are 2–12× faster: a named edit changes one entry instead of rebuilding positions and a correspondence.
- Compile is about 10% slower and a topology replace 12–23% slower: each compiled graph clones its nodes' parameter cells, so a running graph never shares a cell with its template or document.
- Authoring diagnostics are slower because `GraphDocument::of` now checks every parameter's domain, which compile no longer repeats.
- Block processing is within ±10%, mixed by voice.
- Rendering stays allocation-free per block (`scripts/check-render-allocations.sh`). Its fixed setup counts rose (render_feedback 173 → 364, render_hot_swap 245 → 413) from the per-graph parameter cells. The CLAP audio-thread audit stays at zero, and the Player source and signal audits match the base.
