# Mini notation

`mini` turns short text programs into moondsp patterns and songs.

For a recording, [`@render.audio(text)`](../render/README.mbt.md) plays
the whole score. To edit a running performance, use
[`player.compile(text)`](../player/README.mbt.md).

```text
s("bd hh sd hh").fast(2)
```

The package owns parsing and source identity. It does not choose DSP graphs or
instruments. Parsed events contain controls such as `sound`, `note`, `pan`, and
`room`; the scheduler and host decide how those controls affect audio.
Control arguments may change over time: `gain("1 0.5")` steps through values,
and `lpf(sine.range(400, 2000).slow(4))` follows a signal. See
[mini notation](https://github.com/dowdiness/moondsp/blob/main/docs/mini-notation.md).

## Architecture context

In moondsp's layered design, `mini` is the top-level text-to-pattern authoring
surface:

```text
[ mini ] ← (text notation, document parsing, lowering cache)
   ↓
[ pattern / song ] (exact rational time, event queries, combinators)
   ↓
[ scheduler ] (event-to-voice scheduling & block quantization)
   ↓
[ voice ] / [ engine ] (voice allocation & mixing)
   ↓
[ graph ] (topology validation & compilation)
   ↓
[ dsp ] (primitives: buffers, oscillators, filters, envelopes)
```

- **Upstream consumers**: Web editors (e.g. `web/live/`), REPLs, and live-coding
  interfaces pass text code directly to `mini`.
- **Downstream dependencies**: [`time/`](../time/) provides `Rational`; [`pattern/`](../pattern/) provides `Pat`
  and control types; [`score/`](../score/) provides `ScoreEvent`; [`song/`](../song/) provides `Song`
  layouts; [`identity/`](../identity/) supplies node IDs for live-editing trees.
  `mini` has zero dependencies on audio buffers, DSP, or voice pools.

## API quick reference

| Category | Types / Functions | Key operations |
|---|---|---|
| **Text Parsing** | `parse`, `parse_song` | Parse text into a `@score.Pattern` or a `@timeline.Timeline[@score.Pattern]` |
| **Documents** | `parse_doc` | Parse a document for structural editing |
| **Live Authoring** | `Draft`, `DraftVersion`, `EditTransaction`, `TextEdit` | `Draft(...)`, `state`, `edit`, `reset`, `playback_input`, `check_playback_within`, `locate_origin` |
| **Frozen Playback Input** | `PlaybackInput`, `Playable`, `ScoreInfo` | `PlaybackInput::text`, `compile_program`, `identities`, `identified`; a tracked pattern or song |
| **Programmatic Doc Building** | `MiniDocBuilder` | `MiniDocBuilder`, `sound_atom`, `note_atom`, `sequence`, `fast`, `degrade`, `control`, `every`, `jux` |
| **Song & Utilities** | `@timeline.Timeline[C]` | `bpm`, `duration`, `occurrences`, `repeat` |

## Choose an entry point

The parsers share the source language and document representation.
`parse` and `parse_song` lower material for MoonBit queries. `Draft`
adds stable source identities. Pass the draft's frozen input to
`player.compile` when the host needs those identities across edits.

| Function | Use it when you need |
|---|---|
| `parse` | A playable, composable `@score.Pattern` that retains its changing controls |
| `parse_song` | A `Song` layout plus its authored BPM metadata |
| `parse_doc` | A general graph document |
| `Draft` | Causal atom/reference identities across valid and invalid edits, frozen playback input, and current source locations |

## Parse a pattern

`parse` raises `SourceProblem` on invalid input.

```mbt check
///|
test "parse a layered mini pattern" {
  let music = @mini.parse("s(\"bd sd\") + note(\"C4 E4\")")
  let events = music.events()

  assert_eq(events.length(), 4)
  assert_true(name_of(events[0].value) == "bd")
  assert_true(name_of(events[1].value) == "sd")
  assert_true(pitch_of(events[2].value) == 60.0)
  assert_true(pitch_of(events[3].value) == 64.0)
}
```

Pass `music` directly to [`@render.audio`](../render/README.mbt.md) or `player.compile`.
`music.events()` gives you the notes and drums in the first cycle.
Use `music.events(during=span)` to choose a different interval. To
inspect the control signals that keep changing while a note sounds,
use `music.snapshot().query(span)`.

Inside quoted notation, spaces make a sequence, commas play items together,
and square brackets subdivide a step. The expression language adds named
bindings, `+` overlays, and methods such as `.fast()`, `.slow()`, `.rev()`,
`.every()`, and `.jux()`.

## Derive arpeggios and basslines from chords

A single `chord(...)` progression can feed chords, arpeggios, and a bassline
while staying in sync across voice leading and transposition:

- `.rootless()` omits the chord root from upper voicings on 4+ tone chords
  (triads stay intact, and slash basses like `C/B` are left to the bass part).
- `.arp()` arpeggiates each resolved voicing in ascending order; `.arp("0 1 2 3")`
  indexes into the voicing with Euclidean octave wrapping (`-1` wraps an octave
  below `0`).
- `.bassline()` / `.bassline("E1 G2")` projects a smooth root/slash bassline
  in the requested register. Use `.bass("root")` when you want to constrain the
  lowest note *inside* the chord voicing itself, and `.bassline(...)` when you
  want a separate bass part.
- `.transpose(n)` keeps the progression in harmony state so every derived role
  shifts by the exact same semitones.

```mbt check
///|
test "share one voice-led progression across pad, arp, and bassline" {
  let src =
    #|let prog = chord("Cm9 Bmaj9").range("E3 G4").rootless().voiceLead().transpose(2);
    #|$: prog.s("pad")
    #|$: prog.arp("0 1 2 3").s("epiano")
    #|$: prog.bassline("E1 G2").s("bass")
  let events = @mini.parse(src).events()
  assert_true(events.length() > 0)
}
```

## Handle errors

Parse errors include a source position when one is available. Do not replace a
working pattern until parsing succeeds.

```mbt check
///|
test "invalid mini input raises a SourceProblem" {
  try @mini.parse("s(\"bd\") trailing") catch {
    problem => assert_true(problem.to_string().contains("position"))
  } noraise {
    _ => fail("expected a parse error")
  }
}
```

The browser editor follows the same rule: invalid text leaves the last accepted
pattern playing.

### Identity across edits

`Draft` owns text and source lifetimes. Submit each editor transaction through
`edit(EditTransaction::EditTransaction(base~, edits~))`. Every `TextEdit` uses
half-open **old-document UTF-16** coordinates. All ranges are validated before
anything changes; stale versions, overlapping/out-of-range edits, and boundaries
inside surrogate pairs are rejected. There is no inferred full-text setter.

Replacing an atom with the same spelling still retires it. Empty transactions
do not advance the version. Separate inverse edits must remain separate
transactions: composing them to an empty change would erase identity history.
Whitespace at an atom boundary preserves identity only while its lexical extent
and role remain unchanged. Graph node IDs and musical seeds are independent.

Completed atom and reference facts survive missing outer delimiters. Recognition
uses the existing expression/notation parsers and recovers at semicolon
boundaries and top-level pattern line boundaries (with or without `$:`), not
invented closing tokens. A reference
binding survives only while its declaration stays uniquely provable. Ambiguity,
undefined names, opaque preceding scope, and deletion retire the binding; undo
does not revive it.

`playback_input()` returns a frozen `PlaybackInput` or a version-tagged
`DraftDiagnostic`. The input owns the captured text and the
identities of its parts. Later edits leave that input intact.

`Draft::check_playback_within(window)` returns `Result[Playable, DraftDiagnostic]`.
On success, `info` describes the tempo, loop or song layout, part outline,
warnings, layers and effects, and `spendings` says how much the text spends of
each budget that decided it. A song's identities follow its declared
part IDs and section names (ADR-0032). `PlaybackInput::compile_program()`
produces a `@score.ScoreProgram` for inspecting or querying a tracked pattern
or song via `@score.ScoreVM`.

[`Player::compile(input)`](../player/README.mbt.md) binds the score to the player's sample rate, block
window, catalog and voice patches. It returns a `Cue` or raises
`@player.CompileError`, which tells why.
`Draft::signal_graphs(buckets~)` raises `SignalGraphError` on an invalid
bucket count, source failure or failed time query.

`PlaybackInput::text(text)` is the input a Draft with no history would
prepare, for a caller that keeps no Draft: its events carry origins local to
that text, which no other Draft can locate (ADR-0040).

`identities()` gives the numbers of an input, and `PlaybackInput::identified(text, identities, catalog~)`
makes the same input from them in another instance of the program. The two belong
together: only a wrong count of numbers is noticed.

`locate_origin(event)` returns `Located(atom_range, reference_ranges)` with
outer-to-inner reference ranges, or `Unavailable(SourceReset | AtomRetired |
BrokenReference | Untracked)`. It requires the entire original binding path, not a partial
match. Old-version origins can remain locatable during invalid drafts.

Literal content has a separate `SourceFrameId`. Offset-only edits preserve it;
editing any part of that content retires it without necessarily retiring every
atom. `draft.wire_lookup()` exposes checked scalar-wire lookups for authoring
adapters: `locate_frame(epoch, serial)` resolves a surviving literal to its
current content range, and `locate_origin(epoch, atom_serial, path)` validates
the complete scalar reference/binding/definition path from onset transport.
Neither lookup infers continuity from spelling, pitch, or nearby text.

A text over 8192 UTF-16 code units remains editable but is not read and cannot
prepare playback. As with a mistake above the score, what is known of it moves
with the edits. Confirmed source-mode changes and
explicit `reset` establish fresh source epochs. Unknown syntax alone does not
select a new mode. Current indices and the internal last-valid document are
bounded; no per-spelling allocation history is retained. Checked serials and
revisions never wrap. `Draft(...)` raises `DraftEditError` on epoch exhaustion;
`edit` and `reset` return explicit errors without partially changing the draft.
The Draft checks syntax and source limits as the text changes.
`check_playback_within(window)` checks document work and placement bounds
for the requested window. The compiler also checks transforms against the
destination's tick grid and reserves the work to execute the score.

The live editor uses the JS-target `browser/authoring` adapter to keep this Draft
in the document worker, independent of AudioContext lifetime. Once the page knows
the player's audio format, `player_query_window` parses it into the
scheduler's window and `check_draft_within` gives that window to the Draft, so
the editor reports oversized sources before Play.
CodeMirror edits,
immutable Worklet submission, version-correlated receipts, and scheduler exact
capability retention are connected. Actual dispatched onsets now drive code and
inline notation pulses in both Pattern and Song; see the
[browser observation contract](https://github.com/dowdiness/moondsp/blob/main/docs/browser-api-contract.md#dispatched-onset-observation).

## Parse a song

`parse_song` returns the layout and its authored tempo together.

```mbt check
///|
test "parse song layout and tempo" {
  let parsed = @mini.parse_song(
    "song(bpm(96),section(\"groove\",4,s(\"bd*4\")),part(\"g1\",\"groove\"))",
  )

  assert_true(parsed.bpm() == Some(96.0))
  assert_true(parsed.duration() == @time.Rational::from_int(4))
}
```

A song contains named `section` definitions and ordered `part` placements.
Write `bpm(96);` before the song or `bpm(96)` inside it. Either form
travels with the `Song` through `map`, `repeat` and `@render.audio(song)`.
Pass the Mini text directly to `@render.audio(text)` to include a top-level delay or master declaration.

## Live-editing documents

`parse` creates a `@score.Pattern` from the text alone, with
deterministic graph IDs, not causal source identities: reparsing an edit gives
unchanged subtrees the same IDs.

Use `Draft` rather than reparsing when editing needs exact source continuity.
Parsing remains whole-source; this is not token-level
incremental parsing. A Draft needs no disposal: dropping it releases it, and
`PlaybackInput` values prepared from it own the identities of their text.

## Parser model

The production parser is handwritten MoonBit. It parses directly into runtime
patterns or identity-bearing pattern documents; it does not expose a public AST
or CST. The loom CST work under `specs/loom-mini-cst/` is an evaluation path,
not the production parser.

Mini depends on `pattern`, `song`, and `identity`, but not on DSP, graph, voice,
or scheduler packages.

## Learn the language

- [Live-coding cookbook](https://github.com/dowdiness/moondsp/blob/main/docs/guides/live-coding-cookbook.md) — short,
  playable recipes.
- [Mini notation reference](https://github.com/dowdiness/moondsp/blob/main/docs/mini-notation.md) — complete syntax and
  supported chord names.
- [Mini-to-graph boundary](https://github.com/dowdiness/moondsp/blob/main/docs/mini-graph-authoring-boundary.md) — how
  controls reach graph templates without mixing package responsibilities.
