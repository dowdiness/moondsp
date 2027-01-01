# moondsp

A text-first live music editor and deterministic DSP audio engine written in [MoonBit](https://www.moonbitlang.com/). Write patterns, arrange songs, and design custom synths and effects in a single plain-text score—with inline visual controls that edit the same text and audio that plays without interruption.

[Launch Playground](https://moondsp.koji-ishimoto.workers.dev/) · [Mini Notation](https://github.com/dowdiness/moondsp/blob/main/docs/mini-notation.md) · [Sound Notation](https://github.com/dowdiness/moondsp/blob/main/docs/sound-notation.md) · [Engine Architecture](https://github.com/dowdiness/moondsp/blob/main/docs/engine-architecture.md)

---

<img src="https://raw.githubusercontent.com/dowdiness/moondsp/main/docs/assets/preview.gif" alt="moondsp live editing preview" width="680" />

**Demo with audio** — unmute the video below to hear live edits as they play:

<table><tr><td width="680">

https://github.com/user-attachments/assets/a3e1d5c6-4e27-4280-960d-7516da79e524

</td></tr></table>

---

## Why moondsp

- **One score, text as truth**: Visual controls and code edit the exact same plain-text document. There are no hidden parameters, proprietary project files, or separate sequencer states—every visual edit writes standard text that works with version control, sharing, and AI tools.
- **The editor is the instrument**: Melody, chord, drum-grid, and parameter controls unfold directly beneath the phrase at your cursor, with shared Undo and no switching between windows or inspector panels.
- **Uninterrupted live coding**: Draft text, accepted score, and currently sounding audio stay strictly separated. Invalid edits never silence playback, and updates to both musical patterns and custom sound definitions take effect live.
- **Deterministic real-time DSP core**: Compiled signal graphs, exact rational-time pattern scheduling (zero floating-point drift), and zero steady-state audio-thread heap allocations (verified in CI on both WasmGC and Native C)—powering the browser editor, CLI, MoonBit libraries, and a native CLAP prototype from one codebase.

---

## Write music and sounds in one file

A score can define its own instruments and effects right above the music, and both update live while playing:

```text
sound beep(pitch, open = 2000) { output 0.4 * saw(pitch).lpf(open) * decay(0.4); }
sound echo(signal, time) { output signal + 0.6 * self.ago(time).lpf(1500); }

note("a4 ~ e5 a5").s("beep").open("500 4000").echo(0.3)
```

Sound definitions support band-limited oscillators, filters, waveshaping (`.warm`, `.fold`), lo-fi quantization (`.crush`, `.rate`), feedback delay (`self.ago`), 1-sample feedback FM, and tuned comb resonators—alongside built-in drums, synths, and sampled instruments. The same sound notation runs identically in the browser editor and the CLI. See **Write a sound** in Help or the [Sound Notation guide](https://github.com/dowdiness/moondsp/blob/main/docs/sound-notation.md).

---

## Quick start

### In the browser

Open **[Playground](https://moondsp.koji-ishimoto.workers.dev/)** and press `Ctrl / ⌘ + Enter` to play.

| Shortcut | Action |
|:---|:---|
| `Ctrl / ⌘ + Enter` | Play / Pause |
| `Ctrl / ⌘ + Shift + Enter` | Restart from beginning |
| `Ctrl / ⌘ + Z` | Undo (shared across code and visual edits) |
| `Ctrl / ⌘ + Shift + Z` | Redo |
| `Escape` | Return focus to code |

### From the command line

Render a score to WAV or note-event JSONL, inspect live-playback budget limits, or compare how two versions of a score sound:

```bash
# Inspect diagnostics, budget headroom, and sound summary, then render WAV
moon run cli/main --target native --release -- examples/kalimba-garden.mini -o song.wav

# Render a seamless loop normalized to -1 dB, or measure a specific cycle range
moon run cli/main --target native --release -- examples/loop-cycle.mini --loop --normalize -1 -o loop.wav
moon run cli/main --target native --release -- examples/kalimba-garden.mini --cycles 16..32

# Diff how the sound changed between two versions of a score
moon run cli/main --target native --release -- new.mini --compare old.mini
```

Running without a score prints all CLI options, syntax summaries, and available built-in sounds. Output format and exit codes are documented in [`tests/cram/cli.md`](https://github.com/dowdiness/moondsp/blob/main/tests/cram/cli.md).

### In MoonBit

Import `"dowdiness/moondsp/render"` and `"dowdiness/moondsp/mini"` in `moon.pkg` to turn a [Mini](https://github.com/dowdiness/moondsp/blob/main/docs/mini-notation.md) score into WAV bytes. The standard sound bank is included, and `raise` lets your app handle score or encoding errors.

```mbt check
///|
fn piano() -> Bytes raise {
  @render.audio(@mini.compile("note(\"C4 E4 G4\").s(\"piano_c4\")")).wav()
}

///|
test "piano example" {
  assert_true(piano().length() > 44)
}
```

Add `"dowdiness/moondsp/score"` and `"dowdiness/moondsp/song"` to compose directly with MoonBit values:

```mbt check
///|
fn melody() -> @render.Audio raise {
  let tune = @score.sequence([@score.note(60), @score.rest(), @score.note(67)])
  @render.audio(
    @song.from_pattern(tune.gain(0.5).fast(2).room(0.3) + @score.sound("bd")),
  )
}

///|
test "melody example" {
  assert_true(melody().frames() > 0)
}
```

Both calls render one cycle of a pattern or one pass of a song. Pass `length=Cycles(4)` or `length=Seconds(1.5)` to set a duration, and `ending=LetRing(Seconds(2))` to keep trailing tails and effects without triggering the next downbeat. For a running performance, `@render.player()` uses the same sound bank.

To hear a [four-section piano piece](https://github.com/dowdiness/moondsp/blob/main/examples/compose/main.mbt), run the command below and open `phrase.wav` (edit the notes or `bpm=96` to experiment):

```sh
moon run examples/compose --target native --release
```

See the [checked render examples](render/README.mbt.md) or [write Mini text to a WAV file](https://github.com/dowdiness/moondsp/blob/main/examples/render-to-file/README.md).
For an instrument written in MoonBit, [render takes and find where they part](https://github.com/dowdiness/moondsp/blob/main/examples/takes/README.md).

### Run the browser editor locally

The Live workspace requires Node.js 22.12 or newer:

```bash
npm --prefix web/live ci
npm --prefix web/live run dev
# Open http://localhost:5173/
```

---

## Use moondsp as a library

The core DSP, graph compiler, and pattern scheduler are host-independent and compile to Web AudioWorklet (`wasm-gc`), native C, and standalone MoonBit binaries.

| Goal | Recommended entry point | Start here |
|:---|:---|:---|
| Build a browser instrument with one Power on/off control | `AudioPower` from `@moondsp/browser/audio` owns the context and engine | [Browser package guide](https://github.com/dowdiness/moondsp/blob/main/packages/browser/README.md#choose-an-api) |
| Use an existing `AudioContext` or custom output routing | `PatchEngine` from `@moondsp/browser`; your app owns the context | [Caller-owned context example](https://github.com/dowdiness/moondsp/blob/main/packages/browser/README.md#2-caller-owned-context-example) |
| Turn Mini or MoonBit music into stereo samples or WAV bytes | `@render.audio(source)` | [From a score to stereo audio](render/README.mbt.md) |
| Play and live-edit a score in a MoonBit host | `player.compile(text)`, `cue.start()`, `player.process()` | [Playing a score](player/README.mbt.md) |
| Add custom instruments to a score | `sounds.add_instrument(name, patch)` | [Add your own instrument](render/README.mbt.md#add-your-own-instrument) |
| Play loops of different lengths at one tempo | `@transport.Steps` and `Track` on a shared `Clock` | [Step sequencing on a shared clock](transport/README.mbt.md) |
| Render a custom DSP graph in a MoonBit host | `PatchMixer` and a reusable `AudioBuffer` | [Checked MoonBit examples](engine/README.mbt.md#mount-and-play-a-patch) |
| Build a complete browser keyboard synth | Shared instrument core with vanilla TypeScript or Svelte UI | [Basic synth example](https://github.com/dowdiness/moondsp/blob/main/examples/basic-synth/README.md) |
| Consume isolated sub-layers from an external MoonBit module | Standalone workspace examples (`sound_bank`, `score`, `player`) | [`synth_only`](https://github.com/dowdiness/moondsp/blob/main/examples/synth_only/synth_only.mbt) · [`phrase_export`](https://github.com/dowdiness/moondsp/blob/main/examples/phrase_export/phrase_export.mbt) · [`playback`](https://github.com/dowdiness/moondsp/blob/main/examples/playback/playback.mbt) |

**Current platform notes**: For browser authoring, use `Patch()` to connect signal references without indices, and `update()` for atomic named parameter and gate changes. Mount all patches before the first `play()`. The browser patch API is mono and does not provide timestamped automation or polyphonic note allocation; `@moondsp/browser` is currently packaged as a [locally built tarball](https://github.com/dowdiness/moondsp/blob/main/packages/browser/README.md#1-installation) rather than a published npm release. The native CLAP plugin remains a prototype and is not yet DAW-ready.

---

## Documentation

- **[Mini-Notation Guide](https://github.com/dowdiness/moondsp/blob/main/docs/mini-notation.md)** — Pattern grammar, grouping, polyrhythms, chords, and method chaining.
- **[Sound Notation Guide](https://github.com/dowdiness/moondsp/blob/main/docs/sound-notation.md)** — Writing custom synths, envelopes, waveshapers, and feedback effects inside scores.
- **[Live Coding Cookbook](https://github.com/dowdiness/moondsp/blob/main/docs/guides/live-coding-cookbook.md)** — Practical recipes and arranging techniques.
- **[Engine Architecture & Details](https://github.com/dowdiness/moondsp/blob/main/docs/engine-architecture.md)** — Core design, package map, audio-thread contracts, and development workflows.
- **[Technical Reference](https://github.com/dowdiness/moondsp/blob/main/docs/technical-reference.md)** — DSP node definitions and runtime control surface.
- **[Browser API Contract](https://github.com/dowdiness/moondsp/blob/main/docs/browser-api-contract.md)** — AudioWorklet lifecycle and JS/TS bindings.
- **[CLAP Plugin Guide](https://github.com/dowdiness/moondsp/blob/main/docs/clap-plugin-guide.md)** — Native plugin architecture and C ABI.
- **[Documentation Index](https://github.com/dowdiness/moondsp/blob/main/docs/README.md)** — Full index of design records and references.

---

## Shout-outs & Prior art

`moondsp` is shaped by the ideas of these projects and their creators:

- **[Strudel](https://strudel.cc/)** & **[TidalCycles](https://tidalcycles.org/)** (Alex McLean, Felix Roos) — Cyclic pattern algebra, mini-notation syntax, and frictionless browser live coding.
- **[kabelsalat](https://codeberg.org/froos/kabelsalat)** (Felix Roos) — Zero-overhead DSP graph compilation inside Web AudioWorklet.
- **[Noisecraft](https://noisecraft.app/)** (Maxime Chevalier-Boisvert) — In-browser visual synthesis and topological graph execution.
- **[Sonic Pi](https://sonic-pi.net/)** (Sam Aaron) — Live coding as performance, and making musical programming welcoming and expressive.
- **[FAUST](https://faust.grame.fr/)** & **[mimium](https://mimium.org/)** (GRAME, Tomoya Matsuura) — Functional stream processing and algebraic signal graphs.

---

## License

[Apache-2.0](LICENSE)
