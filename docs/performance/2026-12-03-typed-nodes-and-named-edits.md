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

## One graph type per role (#349 step 10)

Date: 2026-12-04. Base: `main` after step 15 (`12c08fe`). Change: `refactor/one-graph-type`.
`moon bench -p dowdiness/moondsp/graph --target wasm-gc --release`, base and change run alternately, best of two each (ns).

| Benchmark | Base 64/128/256 | Change 64/128/256 | Ratio |
|---|---|---|---|
| process/passthrough | 166/306/587 | 172/312/592 | 1.04/1.02/1.01 |
| process/minimal_voice | 505/964/1880 | 511/965/1870 | 1.01/1.00/0.99 |
| process/fm_voice | 2520/5020/9980 | 2580/5000/9810 | 1.02/1.00/0.98 |
| process/full_voice | 1550/2880/5560 | 1540/2910/5650 | 0.99/1.01/1.02 |
| process/feedback_voice | 2410/4740/9290 | 2650/5090/10300 | 1.10/1.07/1.11 |
| process/stereo_chain | 2920/5470/10500 | 2920/5490/10590 | 1.00/1.00/1.01 |
| hotswap/minimal_voice | 2710/5220/10300 | 2780/5290/10370 | 1.03/1.01/1.01 |
| hotswap/fm_voice | 4130/8050/15590 | 4250/8040/15790 | 1.03/1.00/1.01 |
| hotswap/full_voice | 5180/10000/19440 | 5330/10030/19620 | 1.03/1.00/1.01 |
| hotswap/stereo_chain | 5610/10860/21090 | 5550/10370/20130 | 0.99/0.95/0.95 |

- Inside a cycle every node runs one sample at a time, and each now checks whether it has a second channel. That check costs the feedback voice about 10%, whether written as a loop or as one branch; with no second-channel handling at all it was about 3%. The alternative, a separate mono and stereo dispatch for the per-sample path, would restore the twin node kinds this step removes. The feedback voice stays faster than before step 15 (2.65 against 2.81 µs at 64).
- The crossfade computes its two gains once per sample into preallocated arrays, then mixes each channel in one loop; the stereo hot swap is 5% faster.
- Setup constructions fall with one lane per channel and no cloned parameter cells: render_every_node_kind 2115 → 1878, render_feedback 418 → 367, render_hot_swap 473 → 417, voice_onsets 1213 → 1092 (Stage 0 to final, `scripts/check-render-allocations.sh`), each the same at 1000 and 2000 blocks. The Player source and signal audits match main, and the CLAP audio-thread audit stays at zero.

## A graph owns its output (#349 step 11, prepared renderer)

Date: 2026-12-04. Base: `refactor/prepared-renderer` at `76395fd` (step 11 vocabulary). Change: the graph renders into its own output lanes, read through `left()` and `right()`.
`moon bench -p dowdiness/moondsp/graph -f graph_benchmark.mbt --target wasm-gc --release` and `-p dowdiness/moondsp/voice -f voice_benchmark.mbt`, base and change run alternately, best of two each (ns).

| Benchmark | Base 64/128/256 | Change 64/128/256 | Ratio |
|---|---|---|---|
| process/passthrough | 173/313/593 | 144/265/492 | 0.83/0.85/0.83 |
| process/minimal_voice | 516/968/1880 | 484/903/1750 | 0.94/0.93/0.93 |
| process/fm_voice | 2580/4980/9700 | 2460/4850/9600 | 0.95/0.97/0.99 |
| process/full_voice | 1530/2890/5600 | 1480/2800/5520 | 0.97/0.97/0.99 |
| process/feedback_voice | 2550/5000/10200 | 2530/4980/9750 | 0.99/1.00/0.96 |
| process/stereo_chain | 2890/5330/10330 | 2760/5140/10050 | 0.96/0.96/0.97 |
| hotswap/minimal_voice | 2740/5150/10030 | 2470/4930/9640 | 0.90/0.96/0.96 |
| hotswap/fm_voice | 4150/7900/15310 | 4070/7730/15220 | 0.98/0.98/0.99 |
| hotswap/full_voice | 5140/9790/18960 | 5120/9640/18870 | 1.00/0.98/1.00 |
| hotswap/stereo_chain | 5410/10070/19350 | 5510/10290/19830 | 1.02/1.02/1.02 |
| voice/voicepool_new (minimal/fm/full) | 60980/141440/256310 | 57140/134680/251810 | 0.94/0.95/0.98 |

- A block no longer copies the output lane into a caller's buffer: the graph replaces non-finite samples in its own lane and zeroes the rest. The copy was most of a passthrough block, which is 15–17% faster; the other graphs gain 1–7%.
- A crossfade renders each side into its own lanes and mixes them into the hot swap's buffers, where it used to copy both into scratch buffers first. The stereo hot swap is within 2.5%, the mono ones up to 10% faster.
- Voices read the graph's lane, so a pool allocates one buffer fewer per slot; `voicepool_new` is 2–6% faster. The voice `set_template` and `note_on` benchmarks are within ±6% (noise).
- Setup constructions fall, each the same at 1000 and 2000 blocks (`scripts/check-render-allocations.sh`, base → change): render_every_node_kind 1881 → 1873, render_feedback 370 → 367, render_hot_swap 921 → 899, tick_demo 26 → 26, keyed_set 317 → 314, keyed_set_rejected 299 → 296, keyed_set_all 321 → 318, keyed_batch_changing 321 → 318, voice_onsets 1095 → 1083, voice_onsets_rejected 1095 → 1083, voice_held_onsets 984 → 972. Every probe returns the same bits as the base, and the CLAP audio-thread audit stays at zero.

## Named documents and read-only outputs (#349 step 16)

Date: 2026-12-05. Base: `main` (`ddc28b8`). Change: `refactor/named-documents`.
`moon bench -p dowdiness/moondsp/graph --target wasm-gc --release`, base and change run alternately, best of two (ns unless noted).

| Benchmark | Base | Change | Ratio |
|---|---:|---:|---:|
| process/passthrough/128 | 288 | 268 | 0.93 |
| process/minimal_voice/128 | 1010 | 956 | 0.95 |
| process/full_voice/128 | 3040 | 3000 | 0.99 |
| compile/minimal_voice | 1440 | 1480 | 1.03 |
| compile/full_voice | 8080 | 8230 | 1.02 |
| external_authoring/replace_node/medium_34_nodes | 417 | 932 | 2.23 |
| external_authoring/replace_node/large_130_nodes | 491 | 2510 | 5.11 |
| external_authoring/reconnect_edge/large_130_nodes | 1720 | 2560 | 1.49 |

- The process benchmarks keep the graph, not its output, after each block: passing a `#valtype` `BufferView` to a generic function such as `@bench.T::keep` cost every block 2–7%, which a read through `get` does not (`read_outputs` stays equal at 1000 and 2000 blocks; removing `#valtype` makes it fail, 4944 → 8944 constructions).
- An edit batch copies the document's name map once, where it copied a node array before; a one-node replace in a 130-node document takes 2.5 µs instead of 0.5 µs. Edits run off the audio thread.
- Analysis sorts the names and builds a name map, so setup constructions rise: render_every_node_kind 1972 → 2330, voice_onsets 1090 → 1171 (`scripts/check-render-allocations.sh`), each the same at 1000 and 2000 blocks. The Player source and signal audits match the base, and the CLAP audio-thread audit stays at zero.

## Reset through `assign` (#349 step 18)

`CompiledNode::reset` restores parameters by calling `assign` for each settable parameter stored at compile, instead of its own per-parameter parse. `bench/voice/note_on`, wasm-gc release, three runs each (ns):

| Benchmark | Base (`189ea162`) | Change | Ratio |
|---|---:|---:|---:|
| note_on/minimal_voice | 106.6 / 108.4 / 109.8 | 133.8 / 128.6 / 127.8 | 1.20 |
| note_on/fm_voice | 230.8 / 228.9 / 224.7 | 252.7 / 262.6 / 264.1 | 1.14 |
| note_on/full_voice | 223.8 / 234.9 / 223.2 | 274.6 / 290.1 / 286.0 | 1.25 |

- Accepted: one definition of each parameter's parse costs 20–60 ns per note-on, against a 2.7 ms block at 48 kHz.
- No allocation is added: every `scripts/check-render-allocations.sh` probe stays equal at 1000 and 2000 blocks. Setup constructions rise with the stored parameters and the step's other changes: render_every_node_kind 2330 → 2389, voice_onsets 1171 → 1234.

## One copy of note-on refusals (#349 step 19)

`VoicePool::note_on` runs `check_note_on` (the one copy of its refusals, also used by CLAP before releasing a retriggered key) and then restarts the slot's graph, which checks the staged batch again. `bench/voice/note_on`, wasm-gc release, three runs each (ns):

| Benchmark | Base (`763d70c3`) | Change | Ratio |
|---|---:|---:|---:|
| note_on/minimal_voice | 121.9 / 124.6 / 125.6 | 132.5 / 133.7 / 136.3 | 1.08 |
| note_on/fm_voice | 241.2 / 250.2 / 244.0 | 255.1 / 265.5 / 264.3 | 1.06 |
| note_on/full_voice | 249.6 / 275.5 / 263.5 | 271.4 / 285.6 / 270.6 | 1.04 |

- Accepted: about 10 ns per note-on for a single definition of the refusals; no allocation is added (every `scripts/check-render-allocations.sh` probe stays equal at 1000 and 2000 blocks, and the CLAP audio-thread audit stays at zero).
