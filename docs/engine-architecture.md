# moondsp — Engine Architecture & Technical Details

This document covers the internal design, runtime contracts, package organization, and development workflows for the `moondsp` audio engine.

For user-focused application concepts, creative goals, and workspace usage, see the [main README](../README.md).

---

## Target Platforms

`moondsp`'s core DSP, graph compilation, and pattern scheduling are completely platform-agnostic and free of browser or host globals:

- **Browser (Web AudioWorklet via `wasm-gc`)**: Compiled via `wasm-gc` for in-browser live coding and real-time synthesis. Automated tests cover rendered PCM, resource lifecycle, and atomic control updates.
- **Native DAWs (CLAP Plugin Prototype)**: Native shared library via MoonBit's C ABI shim. It passes `clap-validator` and exports stable `mb_engine_*` bridge symbols through `#export_name`; real host/DAW loading and an audio-thread allocation audit remain production gates.
- **Host-Independent MoonBit API**: Direct programmatic audio synthesis in pure MoonBit via `PatchEngine` — embeddable into games, tools, or custom runtimes without JavaScript or WebAudio.
- **CLI & Offline Rendering**: Headless command-line entry point for audio rendering, batch synthesis, and automated tests.

---

## How It Works

The engine bridges high-level musical structure to low-level audio signals through an exact rational-time control bridge:

```text
Pattern Engine (Human Time)           DSP Engine (Audio Time)
  Pat.query(arc)                        AudioPatch.process(ctx), AudioPatch.left()
       |                                      |
       v                                      v
  Array[Event[ControlMap]]             VoicePool.process(ctx, L, R)
       |                                      ^
       +-- { note: 60, lpf: 1800, hpf: 80 } --+
           Player.process (48 kHz / 128 samples per block)
```

1. **Pattern Layer (`pattern/`)**:
   - Operates in musical cycles using exact fractions (`Rational`) — zero floating-point timing drift.
   - Combinators like `fast`, `slow`, `rev`, `sequence`, `stack`, and `every` compose complex polyrhythms.
2. **DSP Layer (`dsp/`, `graph/`)**:
   - Declarative signal graphs compile into flat topological execution plans with preallocated render buffers.
   - At 48 kHz / 128 samples, the callback budget is 2.67 ms.
3. **Bridge (`scheduler/`)**:
   - Executes a prevalidated score program per audio block. A separate offline renderer queries MoonBit documents. Both dispatch notes and control changes through the voice pool bindings.

---

## Host-Independent MoonBit API

`PatchEngine` is a platform-independent MoonBit API, requiring no JavaScript wrappers, JSON serialization, or browser globals. Each engine instance manages its mounted patches and render context directly using canonical `Patch` values:

```moonbit
let context = @moondsp.DspContext::DspContext(
  sample_rate=@moondsp.SampleRate(48000.0),
  block_size=128,
)
let engine = @moondsp.PatchEngine::PatchEngine(context)
let sound = engine.mount(
  @moondsp.Patch([
    ("osc", @moondsp.Node::oscillator(@moondsp.Waveform::Sine, 375.0)),
    ("gain", @moondsp.Node::gain("osc", 0.1)),
    ("out", @moondsp.Node::output("gain")),
  ]),
)
let output = context.make_buffer()
sound.play()
engine.process(output)
sound.pause()
sound.unmount()
engine.close()
```

Operations raise the checked `PatchEngineError` type. Mount compiles the patch and prepares its buffers before `process()` renders it.

For browser use, `web/graph-engine.js` adapts this engine to AudioWorklet and Promise-based methods. Its JSON subset accepts oscillator, gain, output, ADSR, filter, and multiply nodes; `update` exposes atomic named parameter and gate updates. See [the browser contract](browser-api-contract.md).

The native facade and browser adapter share lifecycle and mixing through
`engine/lifecycle`. This is an implementation package, not compiler-enforced
`internal`; its generic types are absent from the normal facade interfaces.
`browser/` owns wire decoding and primitive host operations directly via
`Patch::build` and `engine/lifecycle`, exporting the primitive WASM ABI without
duplicating lifecycle state transitions.

---

## Core Engine Features

### 1. Mini-notation Parser (`mini/`)
Converts concise string notation into queryable pattern streams ([Syntax Reference](mini-notation.md)):

```moonbit
let pat = parse_mini!(r#"
  $: s("bd(3,8) [~ sd] [hh*2] sd").fast(2).gain(0.8)
  $: note("c3 e3 g3 b3").gain(0.6).lpf(1800, 2).hpf(80)
"#)
```

Supports sub-groups (`[a b]`), step replication/stretching (`*n`, `/n`), Euclidean rhythms (`bd(3,8)`), and chained modifiers (`.fast()`, `.slow()`, `.rev()`, `.degradeBy()`, `.lpf(hz, resonance?)`, `.hpf(hz, resonance?)`, `.gain()`, `.pan()`, `.every()`, `.jux()`).

### 2. Tagless DSP Algebra (`dsp/`, `graph/`)
The DSP graph definition functions both as an extensible trait-driven algebra and as an optimizable concrete AST:

```moonbit
/// FM Synthesis patch: LFO sweeps carrier frequency through a low-pass filter
fn[T : FilterSym] fm_synth() -> T {
  let lfo = DspSym::oscillator(ArithSym::constant(2.0), Waveform::Sine)
  let freq = range(lfo, 200.0, 400.0)
  let carrier = DspSym::oscillator(freq, Waveform::Sine)
  let filtered = FilterSym::filter(
    carrier,
    FilterMode::LowPass,
    ArithSym::constant(800.0),
    1.0,
  )
  DspSym::output(DspSym::gain(filtered, 0.3))
}
```

- **DSP Primitives**: Sine/saw/square/triangle oscillators, white noise, ADSR envelopes, filters (LPF/HPF/BPF), delay lines with feedback, gain, mix, hard clip, and equal-power pan.
- **Runtime Graph Hot-Swap & Topology Editing**: Equal-power crossfades between different graphs on the fly; insert, replace, and remove nodes without audio dropouts.

### 3. Polyphonic Voice Pool (`voice/`)
- 32+ simultaneous voices with deterministic priority stealing (`idle` > `oldest releasing` > `oldest active`).
- Generation-tagged handles prevent stale note control across voice reuse.
- Two-stage silence detection (every envelope idle AND output buffer silent).
- Per-voice equal-power stereo panning.

---

## Package Map & Architecture

```text
Musical authoring and playback:
[ mini ] → [ pattern / song ] → [ scheduler ] → [ voice ] → [ graph ] → [ dsp ]

Host-controlled graph playback:
[ browser / custom host ] → [ engine ] → [ graph ] → [ dsp ]

Shared authoring identity:
[ identity ] → [ pattern ]
             → [ song ]
             → [ graph ]
```

### Core Engine (Platform-Agnostic)

| Package | Role & Responsibility | Key Types / Entry Points |
|---|---|---|
| [`dsp/`](../dsp/README.mbt.md) | Sample buffers, oscillators, envelopes, filters, delay lines, equal-power pan gains, and tagless DSP traits | `DspContext`, `AudioBuffer`, `Oscillator`, `Adsr`, `Svf`, `DelayLine`, `PanPosition`, `ArithSym`, `DspSym` |
| [`graph/`](../graph/README.mbt.md) | DAG compilation, topological sorting, keyed runtime controls, block-boundary hot-swap, and topology editing | `Patch`, `PatchBuilder`, `Signal`, `Node`, `AudioPatch`, `LivePatch` |
| [`engine/`](../engine/README.mbt.md) | Host-independent patch lifecycle management, typed mount handles, and multi-patch mono buffer mixing | `PatchEngine`, `MountedPatch`, `PatchEngineError` |
| [`voice/`](../voice/README.mbt.md) | Polyphonic voice pool with priority voice stealing, generation handles, ADSR lifecycle, and equal-power stereo panning | `VoicePool`, `VoiceHandle`, `VoiceState`, `VoiceStatus`, `NoteGate` |
| [`identity/`](../identity/README.mbt.md) | Type-safe stable node identifiers and monotonic revision tokens for structural live-editing trees | `PatchNodeId`, `PatternNodeId`, `SectionId`, `SectionLayerId`, `OccurrenceId`, `Revision` |
| `time/` | Exact `Rational` musical time (leaf package below both `pattern` and `transport`) | `Rational` |
| [`pattern/`](../pattern/README.mbt.md) | Queryable musical pattern algebra with exact `@time.Rational` time, polyrhythmic combinators, and `ControlMap` events | `Pat[A]`, `TimeSpan`, `Event[A]`, `ControlMap`, `sequence`, `stack`, `controls`, `PatternDoc` |
| [`palette/`](../palette/) | Built-in sound vocabulary for score events and consumers that do not need the pattern engine, such as embedded sequencers | `Sound`, `Kind`, `Note`, `Catalog` |
| [`score/`](../score/) | Composes playable patterns from notes, sounds played by name, and rests | `Pattern`, `note`, `sound`, `play`, `rest`, `sequence`, `stack`, `ScoreEvent` |
| [`mini/`](../mini/README.mbt.md) | Mini-notation parsing, causal draft editing, and frozen playback inputs with exact pattern origins | `parse`, `parse_song`, `parse_doc`, `Draft`, `PlaybackInput` |
| [`timeline/`](../timeline/README.mbt.md) | Places layered sections on a timeline | `section`, `arrange`, `Section`, `Timeline` |
| [`song/`](../song/) | A pattern or a timeline with its tempo, effects and sounds, checked against the playback budgets | `Song`, `from_pattern`, `from_timeline`, `SongInfo`, `SongProblem` |
| [`meter/`](../meter/) | Pure immutable musical time coordinates and exact sample/cycle grid conversions (zero mutable clock state) | `SampleRate`, `Tempo`, `BlockFrames`, `TickGrid`, `InvalidSampleRate`, `InvalidBlockSize`, `TempoOutOfRange` |
| [`transport/`](../transport/README.mbt.md) | One musical clock, exact sample and position conversions, and independent step loops with live edits | `Clock`, `Reachable`, `StepRate`, `StepLayout`, `Steps[T]`, `Track[T]`, `Playhead[T]`, `Cue[T]`, `StepView[T]`, `NextStep[T]`, `LoopView[T]`, `Sequencer[T]`, `StepLayoutError`, `LoopLengthChange`, `ClockStatus`, `BlockStatus` |
| [`step_score/`](../step_score/) | Step grids of up to 64 slots, each a sound or a rest, with equal subdivisions in each cycle, for embedded playback | `GridShape`, `GridError`, `StepScore` |
| [`step_score/mini/`](../step_score/mini/) | Strict offline conversion: capture the Mini prefix described by a checked `GridShape` and repeat it as a step grid, without a live player or parameter locks | `lower_steps`, `emit_steps` |
| [`scheduler/`](../scheduler/README.mbt.md) | Audio block quantization on the transport clock, note lifecycle tracking, and voice-scope reconciliation | `PatternScheduler`, `PatternVoiceScope`, `SongVoiceScope` |
| [`player/`](../player/README.mbt.md) | Compiles scores for a specific clock and voice layout. Drives playback, tempo, gain and effects and renders into owned buffers (ADR-0029, ADR-0047). Each instrument uses a `VoicePatch` with pitch, gate and control bindings (ADR-0035). | `Player`, `Score`, `Cue`, `Sounds`, `SetupError`, `CompileError`, `StartError`, `ReplaceError`, `PlayError`, `FaultReason`, `PlayState`, `ScoreKind`, `VoicePatch`, `NoteVoice`, `SamplerVoice` |
| [`instrument/`](sound-notation.md) | Reads the sounds written above a score into the patches of a `Sounds` bank (ADR-0053, ADR-0056). | `read`, `Document` |
| [`instrument/text/`](../instrument/text/) | Reads such a text for Mini, beside the samples of a project: at once, or while it is edited in a `Draft` | `read`, `heading` |

### Platform Adapters & Native Scaffolding

| Package / Directory | Role & Responsibility | Key Files / Entry Points |
|---|---|---|
| [`browser/`](../browser/README.md) | Exports for JavaScript: graphs in an AudioWorklet, scores in a worker | `graph_host_*`, `score_*`, `player_*`, `browser_abi.baseline` |
| [`packages/browser/`](../packages/browser/README.md) | Local distribution bundle for `@moondsp/browser` (TypeScript declarations, JS API wrapper, processor, release Wasm) | `PatchEngine`, `Patch`, `PatchUpdate` |
| [`examples/basic-synth/`](../examples/basic-synth/README.md) | Shared synth core with framework-free TypeScript and Svelte 5 UI adapters | `AudioView`, `AudioActions`, `App.svelte`, `startApplication` |
| [`clap/engine/`](../clap/engine/README.mbt.md) | Polyphonic subtractive synth engine core tailored for CLAP plugins (preallocated voices, note ID / wildcard matching) | `ClapSynth`, `PARAM_*`, `default_patch` |
| [`clap/host/`](../clap/host/README.mbt.md) | Flat primitive integer-handle C-ABI bridge exposing scalar getters/setters without object leaking | `engine_create`, `engine_destroy`, `engine_note_on`, `engine_process`, `engine_set_param` |
| [`clap/plugin/`](../clap/plugin/README.md) | Native CLAP plugin payload, C ABI shim, build scripts, and `clap-validator` automation | `moondsp_clap.c`, `moondsp_clap_moonbit.h`, `clap_payload.mbt` |
| [`render/`](../render/README.mbt.md) | Records Mini or MoonBit music and captures player output as stereo samples or WAV bytes | `audio`, `capture`, `player`, `Audio` |
| [`presets/recordings/`](../presets/recordings/) | Factory FLAC files shared by `render` and CLI | `file`, `files` |
| [`sample_files/`](../sample_files/README.mbt.md) | The manifest that names the samples of a project | `parse_manifest`, `load` |
| [`codec/pcm/`](../codec/pcm/README.mbt.md) | A WAV or FLAC recording as PCM at the rate of its host. Offline only | `decode` |
| [`cli/main/`](../cli/main/), [`cli/`](../cli/), [`cli/check/`](../cli/check/), [`cli/render/`](../cli/render/) | The `moondsp` command line, with behavior in [`tests/cram/cli.md`](../tests/cram/cli.md) | `run_cli`, `@check.check`, `@render.Job` |

---

## Repository Layout

```text
├── dowdiness/moondsp   Library public API facade (re-exports dsp, graph, engine, voice, identity)
│
├── Core Engine (Platform-Agnostic)
│   ├── dsp/            DSP primitives, filters, oscillators, Finally Tagless algebra
│   ├── graph/          Compiled graph runtime, topology editing, hot-swap, control binding
│   ├── engine/         Host-independent graph lifecycle, typed handles, mono mixing
│   ├── voice/          Polyphonic voice pool with priority stealing and stereo mixdown
│   ├── identity/       Stable ID wrappers and revision tokens for incremental editing
│   ├── time/           Exact Rational musical time (leaf below pattern and transport)
│   ├── pattern/        Pattern engine: spans, combinators, and control maps (zero DSP dep)
│   ├── palette/        Built-in sound vocabulary without a pattern dependency
│   ├── meter/          Pure musical time coordinates (SampleRate, Tempo, BlockFrames, TickGrid)
│   ├── score/          Score events with pattern controls
│   ├── mini/           Mini-notation parser: text expressions to Pat[ControlMap]
│   ├── song/           Long-form song layout: sections, layers, parts, playback entries
│   └── scheduler/      Bridges pattern events to voice pool and DSP parameter binding
│
├── Platform Adapters & Frontends (`cli/`, `browser/` and `clap/` are modules of their own, joined by `moon.work`)
│   ├── browser/        Exports for AudioWorklets and workers (wasm-gc)
│   ├── web/            Browser demo UI and AudioWorklet processor
│   ├── browser/probes/ Browser integration test wrapper (Playwright)
│   ├── packages/browser/       Packaged JS/TS API, Worklet, and release Wasm
│   ├── packages/browser/host/  Separate JS-target MoonBit lifetime binding
│   ├── examples/basic-synth/   Shared core with vanilla and Svelte adapters
│   ├── clap/engine/   Native CLAP synth engine core around graph + voice pool
│   ├── clap/host/     Primitive integer-handle bridge for C CLAP shims
│   ├── clap/plugin/   Native CLAP prototype payload and C ABI shim (passes clap-validator)
│   ├── cli/            The `moondsp` command line
│   └── cli/main/       Its executable
│
└── docs/               Architecture blueprint, technical reference, ADRs, performance findings
```

---

## Performance & Audio-Thread Contract

The audio callback budget at 128 samples / 48 kHz is **2.67 ms per block**.
Graph compilation and buffer preparation happen before playback.

Benchmark results depend on the graph, target, toolchain, host, and measurement method; measured findings and limits are summarized under [`docs/performance/`](performance/README.md).

- **Design requirement**: Audio rendering is designed around pre-allocated buffers without allocation in the hot sample path.
- **Measured scope**: The [Wasm-GC sine allocation investigation](performance/2026-09-20-dsp-and-authoring-summary.md#sine-allocation) verified removal of the oscillator's scratch allocation and observed zero GC in measured fixed AudioWorklet windows. It also recorded an output underrun: these results do not prove zero allocation for the whole engine or glitch-free playback.
- **Control path**: Browser control decoding and transactional validation allocate outside the sample loop; a whole-audio-thread allocation and GC audit remains a separate gate.

---

## Engine Development Workflows

### Prerequisites
- [MoonBit toolchain](https://www.moonbitlang.com/): pinned in [`.moonbit-version`](../.moonbit-version), which CI, `.agents/setup` and the Cloudflare build read.
- Node.js 22.12+ (22.x LTS) and npm 11.19.0+

### Core Engine Verification
```bash
# Check types and compilation across all targets
moon check --target all --deny-warn

# Run the test suite on all targets
moon test --target all --deny-warn

# Test specific packages
moon test .
moon test pattern

# Format code and update interfaces
moon info && moon fmt

# Check a score from the command line (also --target wasm)
moon run cli/main -- examples/kalimba-garden.mini
```

### Live Application Development (`web/live`)

This builds and runs the text-first interactive editor shown in the main demo:

```bash
# Install dependencies and start Vite dev server
npm --prefix web/live ci
npm --prefix web/live run dev
# Open http://localhost:5173/
```

To create a production bundle:
```bash
npm --prefix web/live run build
npm --prefix web/live run preview
```

### Standalone Engine Demo & Package Distribution

```bash
# Serve the low-level standalone engine proof (web/)
./playwright-serve.sh 8000
# Open http://127.0.0.1:8000/

# Pack and test the @moondsp/browser distribution
npm run pack:browser
npm run typecheck:browser
npm run test:browser
```

### Native CLAP Plugin Prototype
```bash
scripts/build-clap-prototype.sh     # Build Linux CLAP prototype shared object
scripts/smoke-clap-prototype.sh     # dlopen / process smoke test
scripts/validate-clap-prototype.sh  # Run clap-validator against the build
```

---

## Project Status

| Phase | Status | Summary |
|:---|:---|:---|
| **0 — Platform proof** | Complete | MoonBit `wasm-gc` runs in browser AudioWorklet |
| **1 — DSP primitives** | Complete | Oscillators, filters, envelopes, delay, pan, clip |
| **2 — Graph compiler** | Complete | Compiled graphs, hot-swap, topology editing, stereo |
| **3 — Voice management** | Complete | 32+ voice pool with priority stealing & stereo mix |
| **4 — Pattern engine** | Complete | Rational time, combinators, ControlMap |
| **5 — Pattern × DSP** | Complete | `scheduler/` + `mini/` wire pattern events to voice allocation |
| **6 — incr integration**| In progress | Stable identity plus initial pattern/song authoring groundwork |
| **7+ — Native & Frontends**| Prototype | Browser live UI & CLAP plugin prototype available; DAW production gates underway |
