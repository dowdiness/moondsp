# moondsp

A text-first music editor in the browser. The source document is the score; visual controls operate on that text, and audio plays without interruption.

[Launch in browser](https://moondsp.koji-ishimoto.workers.dev/) · [Engine architecture](docs/engine-architecture.md)

---

![moondsp live editing preview](docs/assets/preview.gif)


<video src="https://github.com/user-attachments/assets/d5f6e781-3512-448d-a395-f3e8c04a79da" controls width="100%"></video>

---

## Principles

- **One score, text as truth**: Visual controls and code edit the exact same document. There are no hidden parameters, proprietary project files, or separate sequencer states. Every visual action writes standard text.
- **The editor is the instrument**: Controls unfold directly beneath the phrase at your cursor. You shape sound where your eyes and code already are, without switching between windows or inspector panels.

---

## Quick start

### In the browser

Open **[Playground](https://moondsp.koji-ishimoto.workers.dev/)** and press `Ctrl/⌘ + Enter` to play.

| Shortcut | Action |
|:---|:---|
| `Ctrl / ⌘ + Enter` | Play / Pause |
| `Ctrl / ⌘ + Shift + Enter` | Restart from beginning |
| `Ctrl / ⌘ + Z` | Undo (shared across code and visual edits) |
| `Ctrl / ⌘ + Shift + Z` | Redo |
| `Escape` | Return focus to code |

A score can define its own sounds, and both change while they play:

```text
sound beep(pitch, open = 2000) { output 0.4 * saw(pitch).lpf(open) * decay(0.4); }
sound echo(signal, time) { output signal + 0.6 * self.ago(time).lpf(1500); }

note("a4 ~ e5 a5").s("beep").open("500 4000").echo(0.3)
```

**Write a sound** in Help and the [sound notation](docs/sound-notation.md) say how.

### In MoonBit

Import `"dowdiness/moondsp/render"` in `moon.pkg` to turn a [Mini](docs/mini-notation.md)
score into WAV bytes. The standard recordings are included. `raise` lets
your app handle a score or encoding error.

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

Add `"dowdiness/moondsp/score"` to compose with MoonBit values.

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

Both calls render one cycle of a pattern or one pass of a song.
Pass `length=Cycles(4)` or `length=Seconds(1.5)` to choose a duration.
For a sample, add `ending=LetRing(Seconds(2))` to keep the last notes
and effects without recording the next downbeat.
For a running performance, `@render.player()` uses the same sound bank.
To hear a [four-section piano piece](examples/compose/main.mbt), run
the command below and open `phrase.wav`. Edit the notes or change
`bpm=96` to try a different tempo.

```sh
moon run examples/compose --target native --release
```

See the [checked examples](render/README.mbt.md) or
[write Mini text to a WAV file](examples/render-to-file/README.md).

### From source

The Live workspace requires Node.js 22.12 or newer.

```bash
npm --prefix web/live ci
npm --prefix web/live run dev
# Open http://localhost:5173/
```

### Command line

```bash
moon run cmd/main --target native --release -- examples/kalimba-garden.mini -o song.wav
```

This says what is wrong with the score, how near it is to the limits of live
playback and how it sounds, and writes the sound. Without a score, it lists every
option and sound. Output and exit status: [`tests/cram/cli.md`](tests/cram/cli.md).

---

## Technical documentation

The audio engine is written in [MoonBit](https://www.moonbitlang.com/), featuring compiled DSP graphs, rational-time pattern scheduling, and multi-target compilation (Web AudioWorklet and native CLAP).

### Use moondsp as a library

| Goal | Recommended entry point | Start here |
|---|---|---|
| Build a browser instrument with one Power on/off control | `AudioPower` from `@moondsp/browser/audio` owns the context and engine | [Browser package guide](packages/browser/README.md#choose-an-api) |
| Use an existing AudioContext or custom output routing | `PatchEngine` from `@moondsp/browser`; your app owns the context | [Caller-owned context example](packages/browser/README.md#2-caller-owned-context-example) |
| Turn Mini or MoonBit music into stereo samples or WAV bytes | `@render.audio(source)` | [From a score to stereo audio](render/README.mbt.md) |
| Play and edit a Mini score in a MoonBit host | `player.compile(text)`, `cue.start()`, `player.process()` | [Playing a score](player/README.mbt.md) |
| Add your own instrument to a score | `sounds.add_instrument(name, patch)` | [Add your own instrument](render/README.mbt.md#add-your-own-instrument) |
| Play loops of different lengths at one tempo | `@transport.Steps` and `Track` on a shared `Clock` | [Step sequencing on a shared clock](transport/README.mbt.md) |
| Render a custom DSP graph in a MoonBit host | `PatchMixer` and a reusable `AudioBuffer` | [Checked MoonBit examples](engine/README.mbt.md#mount-and-play-a-patch) |
| Build a complete keyboard synth | Shared instrument core with vanilla TypeScript or Svelte UI | [Basic synth example](examples/basic-synth/README.md) |
| Write patterns and arrangements in the editor | Mini notation | [Live coding cookbook](docs/guides/live-coding-cookbook.md) |

For browser authoring, use `Patch()` to connect signal references without
indices, and `update()` for atomic named parameter and gate changes. Mount all patches
before the first `play()`. The browser patch API is mono and does not provide
timestamped automation or polyphonic note allocation. Its package is available
as a [locally built tarball](packages/browser/README.md#1-installation), not a
documented npm-registry release. CLAP remains a prototype, not DAW-ready.

- **[Engine Architecture & Details](docs/engine-architecture.md)** — Core design, package map, audio-thread contracts, and development workflows.
- **[Technical Reference](docs/technical-reference.md)** — DSP node definitions and runtime control surface.
- **[Mini-Notation Guide](docs/mini-notation.md)** — Pattern grammar, grouping, and method chaining.
- **[Live Coding Cookbook](docs/guides/live-coding-cookbook.md)** — Practical recipes and arranging techniques.
- **[Browser API Contract](docs/browser-api-contract.md)** — AudioWorklet lifecycle and JS/TS bindings.
- **[CLAP Plugin Guide](docs/clap-plugin-guide.md)** — Native plugin architecture and C ABI.
- **[Documentation Index](docs/README.md)** — Index of all design records and references.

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
