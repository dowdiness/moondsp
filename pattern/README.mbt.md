# Pattern engine

`pattern` describes what happens in musical time. It has no dependency on DSP
graphs, voices, schedulers, or browser APIs.

To make a recording from notes and drums, start with
[MoonBit score patterns](../render/README.mbt.md#write-music-in-moonbit).
`@score.Pattern` keeps each layer's clock and changing controls. Call
`phrase.events()` to inspect the first cycle, or `phrase.events(during=span)`
for a different interval. For individual layers, source
paths or control signals, `phrase.snapshot()` gives you a
`PatternSnapshot[ScoreEvent, Unit]` for the query API below.

On a score pattern, use `fast(2)`, `slow(2)` or `rev()` to change the
timing of both notes and signals. Set a layer's sound with `gain`, `pan`,
`room`, `delay` and `duck`. These use the same control buses as Mini.
Applying `gain(0.5)` twice gives a quarter of the original level. Applying
`pan` twice leaves the last position in effect.

## Architecture context

In moondsp's layered design, `pattern` represents pure musical time and event
streams, situated between text notation and audio-rate scheduling:

```text
[ mini ] (text notation & document parsing)
   ↓
[ pattern ] ← (exact rational time, event queries, combinators, docs)
   ↓
[ song ] (structural section layout & arrangement)
   ↓
[ scheduler ] (event-to-voice scheduling & block quantization)
   ↓
[ voice ] / [ engine ] (voice allocation & mixing)
   ↓
[ graph ] (topology validation & compilation)
   ↓
[ dsp ] (primitives: buffers, oscillators, filters, envelopes)
```

- [`mini/`](../mini/) parses text into a playable `@score.Pattern` or an
  editable `PatternDoc[ScoreEvent]`.
- **Downstream dependencies**: [`identity/`](../identity/) provides stable node
  identifiers and revisions for `PatternDoc`. [`song/`](../song/) and
  [`scheduler/`](../scheduler/) consume patterns over time spans. `pattern` has
  zero dependencies on DSP, audio buffers, voices, or host runtimes.

## API quick reference

| Category | Types | Key operations |
|---|---|---|
| **Musical Time** | `TimeSpan`, `TimeTransform` (over `@time.Rational`) | `TimeSpan::duration`, `TimeSpan::contains`, `TimeSpan::intersect`, `TimeSpan::shift`, `TimeTransform::apply` |
| **Clock conversion** | `Placement` | `to_local_time`, `to_parent_time`, `then` |
| **Core Query & Events** | `Pat[A]`, `Event[A]` | `Pat::pure`, `Pat::silence`, `Pat::from_query`, `Pat::query`, `Pat::same_content`, `Event::shift` |
| **Combinators** | `sequence`, `stack`, `controls`, `+` | `sequence`, `stack`, `controls`, `Pat::entries`, `Pat::material`, `Pat::select_control` |
| **Time Transforms** | `Pat[A]` methods | `Pat::fast`, `Pat::slow`, `Pat::rev`, `Pat::euclid`, `Pat::degrade_by`, `every`, `Pat::jux`, `Pat::filter_map` |
| **Control Helpers** | `ControlMap`, helper functions | `control`, `gain`, `pan`, `lowpass`, `highpass`, `ControlMap::get`, `ControlMap::set`, `ControlMap::merge` |
| **Document & Identity** | `PatternDoc`, `PatternSnapshot[A, Unit]`, `PatternLoweringCache` | `PatternDoc::atom`, `PatternDoc::pure`, `PatternDoc::sequence`, `PatternDoc::stack`, `PatternDoc::lower`, `PatternDoc::lower_with_cache`, `PatternSnapshot::query` |
| **Tracked material** | `PatternSnapshot[A, EventOrigin]`, `SnapshotEvent[A, O]`, `EventOrigin`, `ResolvedReference` | `PatternDoc::atom`, `PatternDoc::control_atom`, `PatternDoc::reference_with_binding`, `PatternDoc::lower_tracked` |

A pattern is a query:

```text
Pat[A] + TimeSpan -> Array[Event[A]] raise QueryError
```

The caller asks for a half-open time span such as `[0, 1)`. The pattern returns
all events that overlap that span. A successful empty result means silence.
If a time transform or event boundary exceeds the rational range, the query
raises `QueryError::TimeOverflow`. This also applies to snapshot queries.
`query_into` leaves the original contents of the destination array intact on
failure, including when an earlier layer has already emitted events.

Use `arc => pat.query(arc)` to pass a query as a function. Custom sources
created with `Pat::from_query` can propagate the same error. Keep callbacks
free of side effects, since rolling back the event array cannot undo a
callback's effects.

```mbt check
///|
test "silence and unrepresentable pattern time are distinct" {
  let pat = @pattern.Pat::pure(1).fast(
    @pattern.TimeScale(@time.Rational::from_int(2)),
  )
  let end_ = 9223372036854775807L
  let arc = @pattern.TimeSpan(
    @time.Rational(end_ - 1L, 1L),
    @time.Rational(end_, 1L),
  )
  let result = Ok(pat.query(arc)) catch { error => Err(error) }
  assert_true(result is Err(TimeOverflow))
  let rest : @pattern.Pat[Int32] = @pattern.Pat::silence()
  assert_true(rest.query(arc).is_empty())
}
```

## Exact musical time

`@time.Rational` (from `dowdiness/moondsp/time`) stores musical positions as reduced `Int64` fractions. This avoids
floating-point drift when patterns are stretched, repeated, and queried over
many cycles.

`TimeSpan` is a half-open interval. Adjacent spans `[0, 1)` and `[1, 2)` do not
overlap, so an event at cycle 1 is returned only by the second query.

```mbt check
///|
test "rational time stays exact" {
  let third = @time.Rational(1L, 3L)
  assert_true(third + third + third == @time.Rational::from_int(1))

  let first_cycle = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  assert_true(first_cycle.duration() == @time.Rational::from_int(1))
  assert_true(first_cycle.contains(third))
  assert_false(first_cycle.contains(@time.Rational::from_int(1)))
}
```

### Convert between section time and song time

A placement describes a local clock within a parent clock. For a section
that starts at cycle 4 and plays at twice its written speed,
`section.to_parent_time(section_span)` places the local interval
`[1/2, 3/2)` at `[4¼, 4¾)` in the song. To query the section for those
beats, use `section.to_local_time(song_span)`.

### Allocation behavior

Pattern-node paths share immutable tails internally. `PatternNodePath::nodes`
still returns an independently mutable array; modifying it cannot change the
stored path or another event's provenance. Lowering prepares invariant leaf
paths before querying.

Rational identity operations and zero-offset span/event shifts can reuse their
immutable inputs. A nonempty intersection can reuse an already contained span.
These optimizations preserve exact values and half-open boundary semantics.
Pattern queries still allocate event and time temporaries; they do not provide
an allocation-free audio-thread contract. See the
[allocation measurements](../docs/performance/2026-10-02-pattern-allocation-summary.md#initial-batch).

`sequence` prepares immutable slot indices and rational bounds when constructed.
Queries translate those bounds into the current cycle and reuse the complete
slot's `[0,1)` child-query span; event-part clipping still uses the requested
query span. `whole_cycles` advances to the cycle end it already computed.
The [follow-up findings](../docs/performance/2026-10-02-pattern-allocation-summary.md#follow-up-loop)
compare these changes with the previous optimized baseline, including actual
Worklet allocation profiles and exact-origin preservation.

## Patterns and events

`Pat[A]` can hold any event value type. `Pat::pure(value)` produces one event
per cycle. `sequence` divides a cycle between patterns:

```mbt check
///|
test "sequence divides one cycle" {
  let pat = @pattern.sequence([
    @pattern.Pat::pure("a"),
    @pattern.Pat::pure("b"),
    @pattern.Pat::pure("c"),
  ])
  let cycle = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  let events = pat.query(cycle)

  assert_eq(events.length(), 3)
  assert_eq(events.map(event => event.value), ["a", "b", "c"])
  assert_true(events[0].part.duration() == @time.Rational(1L, 3L))
}
```

Each `Event` has:

- `whole`: the event's ideal span before the query clips it;
- `part`: the part that overlaps the requested span;
- `value`: the event payload.

This distinction lets the scheduler keep the original note lifetime when a
query starts or ends inside an event.

## Combine patterns

Use `+` to play patterns together:

```mbt check
///|
test "overlay keeps separate events" {
  let notes = @pattern.control(Note, 60.0)
  let drums = @pattern.control(Note, 36.0)
  let cycle = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  let events = (notes + drums).query(cycle)

  assert_eq(events.length(), 2)
  assert_true(events[0].value.get(Note) == Some(60.0))
  assert_true(events[1].value.get(Note) == Some(36.0))
}
```

`p + q` is the concise form of `stack([p, q])`. Overlay preserves both events;
it does not merge their values.

Use `controls` to put several controls on one event. Controls that follow
their own timing over another pattern, such as `.gain("0.3 0.6")`, belong to
`PatternDoc::merge_control`, which lowers them to control buses (ADR-0019).

```mbt check
///|
test "controls shapes one event" {
  let cycle = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  let events = @pattern.controls(
    @pattern.ControlMap::single(Note, 60.0).set(Pan, -0.5),
  ).query(cycle)

  assert_eq(events.length(), 1)
  assert_true(events[0].value.get(Note) == Some(60.0))
  assert_true(events[0].value.get(Pan) == Some(-0.5))
}
```

`ControlMap::set` and
`ControlMap::merge` return new values, and `entries()` returns an owned copy.

## Transform time

The main time operations are:

| Operation | Effect |
|---|---|
| `fast(scale)` | Fit more events into the same span |
| `slow(scale)` | Stretch events across a longer span |
| `rev()` | Reverse events inside each cycle |
| `euclid(rhythm)` | Play on the steps of a Euclidean rhythm |
| `degrade_by(p)` | Drop events with probability `p` |
| `every(n, f)` | Apply a transform every nth cycle |

Each parameter is a type that holds only meaningful values: `TimeScale` (a
positive factor), `EuclidRhythm` (at least one pulse and one step),
`Probability`, `@time.CycleCount` (positive), and `WeightedSlots`.
Parse each parameter where the value enters, before using it in a pattern.

```mbt nocheck
///|
let twice = pat.fast(@pattern.TimeScale(@time.Rational::from_int(2)))
```

`filter_map` changes or removes event values without defining new timing.
`Pat::silence()` returns no events.

## Control patterns

Audio-facing helpers produce `Pat[ControlMap]` values:

- `control` creates any scalar control.
- `continuous` passes `SignalTime` to a function producing a control value.
- `gain`, `pan`, `lowpass`, and `highpass` create common control patterns.

The pattern package only carries these values. Which sound an event plays is
not a control: score events (`@score.ScoreEvent`) carry it beside their
controls. Operations that touch controls work on any payload that implements
`WithControls`. A scheduler or host decides how a control maps to a DSP
parameter.

## Live-editing identity

`PatternDoc[A]` adds stable `PatternNodeId` values and revisions to an
authored pattern tree. Untracked lowering produces a `PatternSnapshot[A, Unit]` with voice-scope
paths. A scope may contain several leaves; its last node is not an exact source
atom. Use `pattern_node_path()` for scope operations, not source highlighting.

Use `PatternLoweringCache` when repeatedly lowering edited documents. Unchanged
subtrees can reuse their previous lowered patterns. Identity, content equality,
and playback entry addresses are separate concepts; changing one does not imply
that the others changed.

Mini notation builds general documents through `mini.parse_doc`; `mini.Draft`
adds causal source witnesses. Direct `Pat` users do not need `PatternDoc`.

### Origin-preserving snapshots

`PatternDoc::atom(id~, source_atom~, value~)` associates a value with an explicit
`identity.SourceAtomId`. `control_atom(id~, source_atom~, key~, value~)` additionally
retains the canonical `control` content signature. A generic atom's musical
content remains unknown.

For named uses, construct `ResolvedReference::ResolvedReference` with
`definition~`, `definition_id~`, `reference~`, and `binding~`, then pass it to
`PatternDoc::reference_with_binding(id~, resolved_reference~)`. Reference,
definition, and binding IDs must share a source epoch. Identity constructors
check positive JavaScript-safe `Int64` components; `mini.Draft`, not this compiler,
allocates non-reused epochs and serials for edited text.

`doc.lower_tracked(cache?)` returns `PatternSnapshot[A, EventOrigin]` or raises
`PatternDocError`. It rejects unattributed primary leaves with `MissingAtomOrigin`
and ordinary references with `MissingReferenceBinding` during lowering. A merge's
right-hand control provider needs no primary origin. `pure`, ordinary
`reference`, and `lower` remain valid general APIs.

`snapshot.query(arc)` returns `SnapshotEvent[A, O]` values. The type `O`
is `Unit` for `lower()` and `EventOrigin` for `lower_tracked()`. An exact
`origin()` carries the atom and outer-to-inner reference bindings. Each event
also exposes its `event()`, `controls()` and `pattern_node_path()`. Use
`snapshot.pat().query(arc)` for plain events or `without_origins()` for a
snapshot with `Unit` origins. Entry keys, periods, musical signatures and
degradation seeds are independent of source IDs.

`snapshot.entries()` lists the canonical members. `entry(index)` returns
`None` for an unknown member. A present member may yield an empty query.
`snapshot.can_loop()` checks whether every member has a bounded period.
A finite query or recording can read a phrase of any period.
`PlaybackEntry::query(arc, at~, onsets~)` reads a
local arc, optionally restricts attacks to a local window, and places events
and controls together. `placement.then(outer)` composes the two clocks.

Lowering derives a [control bus](../docs/decisions/0019-automatic-control-buses.md)
per `PatternDoc::merge_control` and key. `controls.value(key)` gives the
onset value. `controls.trace(key)` returns a `ControlTrace` for a varying
key. Its `value_at(t)` and `value_before(t)` can raise `TimeOverflow`.
An absent value is a valid result when no provider covers that instant.
A provider built from atoms, `pure`, `continuous` and structure or time
nodes can be lowered. A provider that selects or maps events raises
`UnsupportedControl`.

Continuous callbacks receive a `SignalTime` with an integer `cycle`, a
rational `phase` in `[0,1)` and a `before` flag for the left limit. Read
`phase` directly for periodic waveforms. At a boundary, `before` with zero
phase denotes the end of the preceding cycle. `to_double()` approximates
elapsed time for controls that depend on the entire position.

`doc.with_source_frame(frame~)` captures literal-local onset coordinates before
enclosing transforms. It annotates the root without adding a musical graph node
or changing node paths. Exact events expose `source_frame()` and `source_start()`;
the pitch belongs to the event payload. Local time wraps over the notation's whole-cycle repeat span.
`EventOrigin::write_binding_serials(storage, offset, limit)` writes complete
reference/binding/definition triples into caller-owned storage. It returns the
binding count, or `-1` without writing if capacity, epoch, or scalar bounds fail.

Document `every(id~, n~, transform~)` and `jux(id~, transform~)` accept
`TimeTransform::Fast`, `Slow`, or `Reverse`, not pattern callbacks. Arbitrary
callbacks remain available on raw `Pat`. Document every/jux keep their previous
unknown-content policy and broad branch scopes.

`mini.Draft::prepare_playback` captures these witnesses in immutable input.
Tracked Pattern input and tracked Song sections preserve them through scheduler
dispatch. The browser maps observations back through the current Draft; this
package owns neither DOM highlighting nor a browser clock.

## Package boundary

`pattern` depends on `identity` and incremental value traits, but remains
independent of the DSP layers. It can be used as a standalone timing and event
library.

- [Live-coding cookbook](../docs/guides/live-coding-cookbook.md) — use patterns
  in the browser editor.
- [Mini notation reference](../docs/mini-notation.md) — text syntax that lowers
  into this package.
- [Pattern algebra design note](../docs/pattern-algebra.md) — overlay, value
  mapping, and future algebra choices.
