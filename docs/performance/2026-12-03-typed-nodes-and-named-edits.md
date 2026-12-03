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

## Non-finite samples replaced only at owner outputs (#349 step 13)

Date: 2026-12-04. Base: `refactor/graph-capabilities` at `30b0095`. Change: `13b8280`.
`moon bench -p dowdiness/moondsp/graph --target wasm-gc --release`, **one run each** (µs, mean ± σ of 10 batches). A single run per side: treat the ratios as indicative, not settled.

| Benchmark | Base | Change | Ratio |
|---|---:|---:|---:|
| process/fm_voice/64 | 3.58 ± 0.13 | 2.61 ± 0.02 | 0.73 |
| process/fm_voice/128 | 6.89 ± 0.03 | 5.28 ± 0.36 | 0.77 |
| process/fm_voice/256 | 13.68 ± 0.21 | 10.09 ± 0.07 | 0.74 |
| process/full_voice/64 | 2.63 ± 0.01 | 1.71 ± 0.01 | 0.65 |
| process/full_voice/128 | 5.08 ± 0.04 | 3.23 ± 0.01 | 0.64 |
| process/full_voice/256 | 9.87 ± 0.04 | 6.29 ± 0.03 | 0.64 |

- `AudioBuffer::set` no longer checks every written sample for finiteness; each owner checks its output once per block.
- Graph PCM fingerprints and the Player source and signal audits (PCM hash and construction counts) match the base; render probes and the CLAP audio-thread audit stay allocation-free.

## One range runner for every node kind (#349 step 15)

Date: 2026-12-04. Base: `refactor/node-arithmetic-once` at `c97814b`. Change: the working tree on that branch.
`moon bench -p dowdiness/moondsp/graph --target wasm-gc --release`, two runs each, best of two (µs).

| Benchmark | Base | Change | Ratio |
|---|---:|---:|---:|
| process/passthrough/64 | 0.163 | 0.168 | 1.03 |
| process/passthrough/128 | 0.298 | 0.309 | 1.04 |
| process/passthrough/256 | 0.579 | 0.589 | 1.02 |
| process/minimal_voice/64 | 0.513 | 0.510 | 0.99 |
| process/minimal_voice/128 | 0.982 | 0.975 | 0.99 |
| process/minimal_voice/256 | 1.930 | 1.880 | 0.97 |
| process/fm_voice/64 | 2.550 | 2.570 | 1.01 |
| process/fm_voice/128 | 5.000 | 5.010 | 1.00 |
| process/fm_voice/256 | 9.900 | 9.850 | 0.99 |
| process/full_voice/64 | 1.690 | 1.540 | 0.91 |
| process/full_voice/128 | 3.150 | 2.860 | 0.91 |
| process/full_voice/256 | 6.110 | 5.520 | 0.90 |
| process/feedback_voice/64 | 2.810 | 2.410 | 0.86 |
| process/feedback_voice/128 | 5.500 | 4.620 | 0.84 |
| process/feedback_voice/256 | 10.910 | 9.170 | 0.84 |
| process/stereo_chain/64 | 3.230 | 2.890 | 0.89 |
| process/stereo_chain/128 | 5.910 | 5.450 | 0.92 |
| process/stereo_chain/256 | 11.400 | 10.440 | 0.92 |
| hotswap/minimal_voice/64 | 2.740 | 2.720 | 0.99 |
| hotswap/minimal_voice/128 | 5.160 | 5.270 | 1.02 |
| hotswap/minimal_voice/256 | 10.090 | 10.170 | 1.01 |
| hotswap/fm_voice/64 | 4.180 | 4.210 | 1.01 |
| hotswap/fm_voice/128 | 8.130 | 8.160 | 1.00 |
| hotswap/fm_voice/256 | 15.760 | 15.930 | 1.01 |
| hotswap/full_voice/64 | 5.440 | 5.260 | 0.97 |
| hotswap/full_voice/128 | 10.510 | 10.090 | 0.96 |
| hotswap/full_voice/256 | 20.120 | 19.620 | 0.98 |
| hotswap/stereo_chain/64 | 6.000 | 5.780 | 0.96 |
| hotswap/stereo_chain/128 | 11.790 | 10.700 | 0.91 |
| hotswap/stereo_chain/256 | 22.230 | 20.410 | 0.92 |

- Gains, filters, delays, clips and outputs now write each sample once, where they used to copy their input and then process it in place. Full voice and the stereo chain are 8–10% faster; the other block graphs are within ±5%.
- A graph with a cycle runs sample by sample only from the first node that reads a delayed tap lane to the last tap source. The nodes before and after that span run over the whole block. The feedback voice is 14–16% faster than the per-sample interpreter it replaces. With every node running sample by sample, it was 12–29% slower than the base.
- Graph PCM fingerprints match the base. Rendering stays allocation-free per block (`scripts/check-render-allocations.sh`: render_every_node_kind 2115, render_feedback 418 and render_hot_swap 473 fixed setup constructions, the same at 1000 and 2000 blocks). The CLAP audio-thread audit stays at zero.
