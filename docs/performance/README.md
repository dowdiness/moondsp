# Performance findings

Keep decision-bearing results here, not a file per benchmark run. These summaries preserve measured comparisons, rejected approaches and important limits; they are not current whole-engine or hard-real-time guarantees.

| Summary | Use it for |
|---|---|
| [Compiled size](2027-01-02-compiled-size.md) | Time from an edit to its sound, to compile and for a block for 640 to 6,400 notes, and what the words of a note are for (#912). |
| [Looser limits for a score](2027-01-02-looser-limits.md) | Time of a block near the limits that are 8 times as high, and how long large texts take to check. |
| [The modal bank](2027-01-02-modal-bank.md) | Cost and `Float` error of `ModalBank` with 8 to 64 modes (#575). |
| [Loudness in the report](2027-01-02-loudness.md) | How near LUFS, LU and dBTP are to FFmpeg's, and what they cost (#596). |
| [Long texts](2027-01-02-long-texts.md) | Time for a typed letter and for texts made to be slow, up to 65,536 characters (#874). |
| [`ScoreReader` in place of `ScoreVM`](2027-01-01-score-reader.md) | Cost of reading a score without a player, for notation, captures and a phrase (#892). |
| [What the limit for pattern work counts](2027-01-01-what-the-work-limit-counts.md) | Time of a lookup, a step and a note in three browsers, and what the limit of 3,500 refuses without need (#893). |
| [Strings](2026-12-31-strings.md) | Tuning, decay and cost of `.comb` beside a loop, the cost of a vibrato in the pitch itself, and the rejected `fb_sine` (#842). |
| [Names read by a pattern](2026-12-31-names-read-by-a-pattern.md) | Cost of reading note names, chord names and identifiers with a regular expression in place of a loop, and the rejected `get_view`. |
| [Sounds that nothing uses](2026-12-31-sounds-that-nothing-uses.md) | Cost of telling what is wrong in a sound before it is used (#806). |
| [The heaviest slot at its speed](2026-12-31-the-heaviest-slot-at-its-speed.md) | How often a refusal names the wrong step, and what choosing by speed costs (#800). |
| [Divide, max and min](2026-12-31-divide-max-min.md) | Cost of the three calculations, and what an average between samples would gain (#858). |
| [Crush and rate](2026-12-30-crush-and-rate.md) | Wrong tones and cost of steps in level and in time (#841). |
| [Warm and fold](2026-12-30-warm-and-fold.md) | Wrong tones, treble, tuning in loops and cost of the two curves that bend a wave (#841). |
| [A cleaner saw and square](2026-12-30-a-cleaner-saw-and-square.md) | Wrong tones, loudness and cost of an oscillator that rounds its edges (#841). |
| [Types and one function for each operation in the score program](2026-12-30-names-in-the-score-program.md) | Cost of playing, following and compiling a score before and after the score program got types and natural names. |
| [The engine in a worker](2026-12-29-the-engine-in-a-worker.md) | Four trials of where the browser engine runs, long pasts, and the cost of a change where every sound is new (#805). |
| [The past of a sound](2026-12-28-the-past-of-a-sound.md) | Cost of an echo inside a sound and after a phrase, and why loops run in pieces (#651). |
| [Sounds written as Mini is](2026-12-27-sounds-written-as-mini.md) | Block time, start-up time and Wasm size after the new sound notation (#651). |
| [Built-in instruments written in the notation](2026-12-26-built-in-instruments.md) | Start-up time, block time and Wasm size with 28 built-in instruments instead of 10 (#651). |
| [Instruments written in a score](2026-12-25-written-instruments.md) | Cost of a written voice beside a built-in one, of an unused instrument, and of reading them (#651). |
| [Layers in one performance](2026-12-24-layers-in-one-performance.md) | Native `--layers` time before and after measuring every layer in one performance, and the cost of voice observation when nobody observes (#740). |
| [Silent pools and zero-level sends](2026-12-24-silent-pools.md) | Native, Node and Chromium cost of rendering before and after skipping pools that cannot sound, the allocation ceilings, and the rejected per-bus skip (#739). |
| [Attack-driven percussion](2026-12-19-dsp-attack-feedback.md) | Dry attack and interval detection, full two-clock performances, tracing and allocation checks (#670). |
| [Stateful composition](2026-12-19-dsp-composition.md) | Direct calls, typed chains and callback placement on Native and Wasm-GC (#395), plus the 2026-12-22 cost of derived decays and phase reads (#396). |
| [A 1 kHz control stream](2026-12-19-dsp-control-meter.md) | Frame timing, history and the cost of reading a mono detector at two sample rates, plus the 2026-12-22 hold-versus-ramp comparison (#395). |
| [One filter for steady and moving cutoffs](2026-12-25-one-filter.md) | Cost and accuracy of `Svf` in place of `Biquad` in a graph. |
| [Independent loops on one clock](2026-12-18-transport-polymeter.md) | Per-track snapshots, live edits, optional displays and allocation checks on native and WasmGC (#666). |
| [First stereo block from a new score](2026-12-17-first-render.md) | Standard voice setup and the cost of decoding unused recordings for a short render. |
| [Playback under pressure](2026-12-15-playback-pressure.md) | Editor coalescing, sustained adoption, compiler overload and paired memory diagnostics (#570). |
| [First use and live changes](2026-12-15-playback-headroom.md) | Cold callbacks, mid-playback decisions and delayed compilation after rests in the browser pilot (#570). |
| [Worklet sample layout](2026-12-13-sample-layout.md) | Registration, replay and PCM exchange costs at the Wasm boundary (#539). |
| [Project samples](2026-12-12-project-samples.md) | Mixed recording playback, allocation counts and CLI memory observations (#539). |
| [CLI onset export](2026-12-12-cli-onsets.md) | Capture capacity, observer allocation audit and peak RSS with and without JSONL (#589). |
| [Browser score admission](2026-12-12-browser-score-admission.md) | Release Wasm stage timings, source and query limits, and the single-grant browser feasibility check before moving admission to a worker (#570). |
| [CLI silence planning for repeating songs](2026-12-09-cli-silence-planning.md) | Plan creation and the first silence check before and after switching from an eager candidate array to lazy iteration (#517). |
| [Player, scheduler, and pattern render-path allocations](2026-12-08-player-scheduler-allocations.md) | Post-#489/#491 wasm-gc allocation audit across player, scheduler, playback, and pattern layers (#428, #371), restoring zero-allocation `BusSignal::eval`, removing hot-path closures, adding `prepare_signal_tail` and active-playback observation/ceiling probes to CI, and attributing remaining immutable `Event`/`TimeSpan`/`Rational` constructions. |
| [Transport step sequencing](2026-12-05-transport-step-sequencing.md) | Direct stepping against the per-block pattern query for a repeating step pattern (#417), the value-and-error return shapes that box on wasm-gc, the `transport_*` zero-growth render probes, the `pattern` dependency's linked footprint on Cortex-M33, the Player audits before and after the transport became public, editing and switching steps while playing without allocating, and the per-block cost of finding the first step from the clock (#441), and the unmeasured RP2350 run. |
| [Player render allocations when nothing plays](2026-12-03-player-silent-render-allocations.md) | The 31-construction floor of every Playing or Ended block on `main`, the in-place transport and idle playback that remove it (#371 step 1), the `scripts/player_allocations` zero-construction check, and the source audit before and after. |
| [Typed nodes, named edits and parsed domains](2026-12-03-typed-nodes-and-named-edits.md) | Compile, topology-edit, authoring and process costs across #349 step 7, and the per-graph parameter cells behind the setup allocation counts. |
| [Playback admission of nested sequences](2026-11-27-playback-admission-sequences.md) | Admission estimates against counted query work for nested and flat spellings, before and after the `TimeMap` sequence query (ADR-0024), the held per-slot fix, the prototype density bound in `pattern` and its soundness sweep, and the `.s(...)` onset requery, fixed in the query. |
| [Tracked and untracked entry allocations](2026-11-25-tracked-untracked-entry-allocations.md) | Executed-construction counts of the Player rendering tracked and untracked patterns and songs across the entry refactor, the two rejected typed source-info variants, and the unexplained song drop (ADR-0028); the playback view's song changes and the rejected per-query closure (ADR-0031). |
| [Sample copy into wasm-gc](2026-11-24-sample-copy.md) | Per-call cost of copying a waveform into a wasm-gc buffer in an AudioWorklet, the chosen 16,384-sample load chunk, the measured start-up cost of the 32 MiB store, the render-path allocation audit of `SamplePlayer`, the realtime loading and playback checks in Chromium, Firefox, WebKit and Safari, and their limits (ADR-0026). |
| [Browser numeric updates](2026-10-23-browser-updates.md) | Mount-bound updates, transitive Wasm allocation counts, biquad scratch removal, primitive diagnostics, and measured AudioWorklet timing limits. |
| [Pattern allocation and onset investigations](2026-10-02-pattern-allocation-summary.md) | Adopted allocation reductions, the comparison baselines, rejected constructor caching, exact PCM/origin checks, profiler-attribution corrections the query cost of root-filled control values, typed control keys, and the shared `TimeMap` (ADR-0024). |
| [Playback and source origins](2026-09-24-playback-and-origin-summary.md) | Player/admission bounds, measured control latency, source-identity experiments and visualization evidence limits. |
| [DSP, graph controls and external authoring](2026-09-20-dsp-and-authoring-summary.md) | Sine, pan, and crossfade trig scratch allocations, the graph oscillator `PhaseStep` render-path allocation (#354), control-update costs, constant-fold barriers, delay-line reset, the accepted feedback-loop cost of per-node runtime state, the cost of an audio-rate phase input (#328), authoring baselines, and the resting and moving cost of `ParamRamp` against `ParamSmoother` with the unmeasured RP2350 run (#450). |

## What to retain

- A result that changes an implementation or acceptance decision, with its source baseline, workload, target/toolchain, method and limitations.
- A failed approach or measurement correction that prevents repeating the same mistake.
- A useful regression baseline, not every full-suite timing dump. Preserve comparable numbers; do not claim speedups from uncontrolled shared-workstation runs.

Summarize overlapping investigations by topic. Prefer extending a concise summary with a clearly dated comparison over adding separate reports, JSON copies and logs for each iteration. New experiments still need an isolated benchmark and exercised behavior before claiming an improvement.

## What was removed

The 2026-10-03 consolidation removed the original report/result files, repetitive benchmark dumps and local reproduction archives after summarizing their useful findings. Version-controlled originals are recoverable from the [pre-consolidation snapshot](https://github.com/dowdiness/moondsp/tree/5a8e495e5ba3524ebe856643fd0526eff3440430/docs/performance). Untracked onset evidence was intentionally deleted from this working tree without creating a backup or uploading it elsewhere.

This reduces the checkout, not existing Git history. The summaries do not promise local replay of deleted profiles/binaries. Reproducing a historical experiment requires its actual inputs from Git history where available, or a new documented measurement. Keep raw data during active investigations; retain it afterward only when its replay value justifies the storage and an explicit storage decision has been made.
