# Mini notation

`mini` turns short text programs into moondsp patterns and songs.

```text
s("bd hh sd hh").fast(2)
```

The package owns parsing and source identity. It does not choose DSP graphs or
instruments. Parsed events contain controls such as `sound`, `note`, `pan`, and
`room`; the scheduler and host decide how those controls affect audio.
Control arguments may change over time: `gain("1 0.5")` steps through values,
and `lpf(sine.range(400, 2000).slow(4))` follows a signal. See
[mini notation](../docs/mini-notation.md).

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
  and `PatternDoc`; [`score/`](../score/) provides `ScoreEvent`; [`song/`](../song/) provides `Song`
  layouts; [`identity/`](../identity/) supplies node IDs for live-editing trees.
  `mini` has zero dependencies on audio buffers, DSP, or voice pools.

## API quick reference

| Category | Types / Functions | Key operations |
|---|---|---|
| **Text Parsing** | `parse`, `parse_song` | Parse string into `Pat[ScoreEvent]` or `ParsedSong[UntrackedPatternSnapshot[ScoreEvent]]` |
| **Documents** | `parse_doc`, `parse_snapshot` | Parse deterministic graph documents or general snapshots without cross-draft source continuity |
| **Live Authoring** | `Draft`, `DraftVersion`, `EditTransaction`, `TextEdit` | `Draft(...)`, `state`, `edit`, `reset`, `prepare_playback`, `check_playback_within`, `locate_origin` |
| **Frozen Playback Input** | `PlaybackInput`, `Playable`, `CompiledMaterial`, `AdmittedMaterial` | `PlaybackInput::text`, `playable_within`, `lower`, `encode_wire`, `decode_wire`; a tracked pattern or song |
| **Programmatic Doc Building** | `MiniDocBuilder` | `MiniDocBuilder::new`, `sound_atom`, `note_atom`, `sequence`, `fast`, `degrade`, `control`, `every`, `jux` |
| **Song & Utilities** | `ParsedSong[C]` | `ParsedSong::song`, `ParsedSong::bpm` |

## Choose an entry point

Every entry point compiles through the same `PatternDoc` lowering, so a
source plays the same events whichever one parses it. `parse` and
`parse_song` are `parse_snapshot` and the song parser without exact source
origins; `Draft` adds them.

| Function | Use it when you need |
|---|---|
| `parse` | The lowered `Pat[ScoreEvent]` of `parse_snapshot` |
| `parse_song` | A `Song` layout plus its authored BPM metadata |
| `parse_doc` | A general graph document |
| `parse_snapshot` | A parsed and lowered document snapshot |
| `Draft` | Causal atom/reference identities across valid and invalid edits, frozen playback input, and current source locations |

## Parse a pattern

`parse` returns `Result`, so callers must handle invalid input.

```mbt check
///|
test "parse a layered mini pattern" {
  let pat = match @mini.parse("s(\"bd sd\") + note(\"C4 E4\")") {
    Ok(value) => value
    Err(message) => fail(message)
  }
  let cycle = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  let events = pat.query(cycle)

  assert_eq(events.length(), 4)
  assert_true(drum_of(events[0].value) == Some("bd"))
  assert_true(drum_of(events[1].value) == Some("sd"))
  assert_true(pitch_of(events[2].value) == Some(60.0))
  assert_true(pitch_of(events[3].value) == Some(64.0))
}
```

Inside quoted notation, spaces make a sequence, commas play items together,
and square brackets subdivide a step. The expression language adds named
bindings, `+` overlays, and methods such as `.fast()`, `.slow()`, `.rev()`,
`.every()`, and `.jux()`.

## Handle errors

Parse errors include a source position when one is available. Do not replace a
working pattern until parsing succeeds.

```mbt check
///|
test "invalid mini input returns an error" {
  match @mini.parse("s(\"bd\") trailing") {
    Err(message) => assert_true(message.contains("position"))
    Ok(_) => fail("expected a parse error")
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

`prepare_playback()` returns a frozen `PlaybackInput` or a version-tagged
`DraftDiagnostic`. Preparing input is **not playback acceptance**. The input owns
its captured text/version/source witnesses; subsequent edits or disposal do not
change it. `Draft::check_playback_within(window)` and `PlaybackInput::playable_within(window)`
return a `Playable`: lowered material a player querying at most `window` can
afford, its `bpm()`, its `window()`, its song parts' `outline()`, and its
`material()`, a `CompiledMaterial` that is a tracked pattern snapshot or a
`Song` of them. A song
contains the identities its source declares: each part's id (or its name) and
its section's name, encoded into the identity alphabet (ADR-0032); the song
parser builds a `Song` directly. `PlaybackInput::playable_within` raises a `SourceProblem`.
`PlaybackInput::text(text)` is the input a Draft with no history would
prepare, for a caller that keeps no Draft: its events carry origins local to
that text, which no other Draft can locate (ADR-0040). A wire without a
`draft` decodes to it.

`encode_wire()` serializes a frozen input as schema-2 JSON:
`{ "schema": 2, "text": ..., "draft": { "version": ..., "sourceMap": ... } }`.
`decode_wire(wire)` returns a `Result`, validating bounded source/wire sizes,
safe integer identities, and complete source witnesses without inferring
identity continuity. The text decides whether the input is a pattern or a
song; the source map must cover exactly what the text declares. It does not
replace `playable_within` or host workload admission.

`locate_origin(origin)` returns `Located(atom_range, reference_ranges)` with
outer-to-inner reference ranges, or `Unavailable(SourceReset | AtomRetired |
BrokenReference)`. It requires the entire original binding path, not a partial
match. Old-version origins can remain locatable during invalid drafts.

Literal content has a separate `SourceFrameId`. Offset-only edits preserve it;
editing any part of that content retires it without necessarily retiring every
atom. `locate_frame_fields(epoch, serial)` resolves a surviving literal to its
current content range. `locate_origin_fields(epoch, atom_serial, path)` validates
the complete scalar reference/binding/definition path from onset transport.
Neither lookup infers continuity from spelling, pitch, or nearby text.

Tracking is limited to 8192 UTF-16 code units; larger text remains editable but
cannot prepare playback. Crossing the limit, confirmed source-mode changes, and
explicit `reset` establish fresh source epochs. Unknown syntax alone does not
select a new mode. Current indices and the internal last-valid document are
bounded; no per-spelling allocation history is retained. Checked serials and
revisions never wrap. `Draft(...)` raises `DraftEditError` on epoch exhaustion;
`edit` and `reset` return explicit errors without partially changing the draft.
A Draft checks every problem the author can cause while the text is edited:
syntax and, after `check_playback_within(window)`, the player's admission
limits over that `@pattern.QueryWindow`. `prepare_playback` never finds a new
problem. Exact lowering runs only when a source is admitted for a window
(`check_playback_within`, `PlaybackInput::playable_within`), once on each path,
and in `PlaybackInput::lower`, which
does not and is for inspecting material; the parser rejects every source it
cannot lower, so a failure there is a compiler bug.

The live editor uses the JS-target `browser_authoring` adapter to keep this Draft
on the main thread, independent of AudioContext lifetime. Once the page knows
the player's audio format, `player_query_window` parses it into the
scheduler's window and `check_draft_within` gives that window to the Draft, so
the editor reports oversized sources before Play.
CodeMirror edits,
immutable Worklet submission, version-correlated receipts, and scheduler exact
capability retention are connected. Actual dispatched onsets now drive code and
inline notation pulses in both Pattern and Song; see the
[browser observation contract](../docs/browser-api-contract.md#dispatched-onset-observation).

## Parse a song

`parse_song` returns the layout and its authored tempo together.

```mbt check
///|
test "parse song layout and tempo" {
  let parsed = match
    @mini.parse_song(
      "song(bpm(96),section(\"groove\",4,s(\"bd*4\")),part(\"g1\",\"groove\"))",
    ) {
    Ok(value) => value
    Err(message) => fail(message)
  }

  assert_true(parsed.bpm() == Some(96.0))
  assert_true(parsed.song().duration() == @time.Rational::from_int(4))
}
```

A song contains named `section` definitions and ordered `part` placements.
Select Song mode in the browser editor before playing one.

## Live-editing documents

`parse_doc` creates a `PatternDoc[ScoreEvent]` from the text alone, with
deterministic graph IDs, not causal source identities: reparsing an edit gives
unchanged subtrees the same IDs.

Use `Draft` rather than reparsing when editing needs exact source continuity.
Parsing remains whole-source; this is not token-level
incremental parsing. A Draft needs no disposal: dropping it releases it, and
`PlaybackInput` values prepared from it own their own source witnesses.

## Parser model

The production parser is handwritten MoonBit. It parses directly into runtime
patterns or identity-bearing pattern documents; it does not expose a public AST
or CST. The loom CST work under `specs/loom-mini-cst/` is an evaluation path,
not the production parser.

Mini depends on `pattern`, `song`, and `identity`, but not on DSP, graph, voice,
or scheduler packages.

## Learn the language

- [Live-coding cookbook](../docs/guides/live-coding-cookbook.md) — short,
  playable recipes.
- [Mini notation reference](../docs/mini-notation.md) — complete syntax and
  supported chord names.
- [Mini-to-graph boundary](../docs/mini-graph-authoring-boundary.md) — how
  controls reach graph templates without mixing package responsibilities.
