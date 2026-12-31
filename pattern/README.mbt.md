# Pattern engine

`pattern` describes what happens in musical time. It has no dependency on DSP
graphs, voices, schedulers, or browser APIs.

To make a recording from notes and drums, start with
[MoonBit score patterns](../render/README.mbt.md#write-music-in-moonbit).
`@score.Pattern` keeps each layer's clock and changing controls. Call
`phrase.events()` to inspect the first cycle, or `phrase.events(during=span)`
for a different interval.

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
[ pattern ] ← (exact rational time, event queries, combinators, control traces)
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

- [`mini/`](../mini/) parses text into `@score.Pattern` / `@score.PatternExpr`.
- **Downstream dependencies**: [`identity/`](../identity/) provides source atom
  and culprit identifiers for control traces and query-cost attribution.
  [`score/`](../score/), [`song/`](../song/), and [`scheduler/`](../scheduler/)
  consume `pattern`'s timing, control-signal, and query-cost primitives.
  `pattern` has zero dependencies on DSP, audio buffers, voices, or host runtimes.

## API quick reference

| Category | Types | Key operations |
|---|---|---|
| **Musical Time** | `TimeSpan` (over `@time.Rational`) | `TimeSpan::duration`, `TimeSpan::contains`, `TimeSpan::intersect`, `TimeSpan::shift` |
| **Clock conversion** | `Placement` | `to_local_time`, `to_parent_time`, `then` |
| **Core Query & Events** | `Pat[A]`, `Event[A]` | `Pat::pure`, `Pat::continuous`, `Pat::silence`, `Pat::from_query`, `Pat::query`, `Event::shift` |
| **Combinators** | `sequence`, `stack`, `+` | `sequence`, `sequence_weighted`, `stack` |
| **Time Transforms** | `Pat[A]` methods | `Pat::fast`, `Pat::slow`, `Pat::rev`, `Pat::iter`, `Pat::late`, `Pat::early`, `Pat::loop_cycle`, `Pat::scramble`, `Pat::ply`, `Pat::euclid`, `Pat::degrade_by`, `every`, `Pat::filter_map` |
| **Control Maps** | `ControlMap` | `ControlMap::single`, `ControlMap::from_iter`, `ControlMap::get`, `ControlMap::set`, `ControlMap::merge` |
| **Control Traces** | `ControlTrace` | `ControlTrace::placed`, `ControlTrace::value_at`, `ControlTrace::value_before`, `ControlTrace::period` |

A pattern is a query:

```text
Pat[A] + TimeSpan -> Array[Event[A]] raise QueryError
```

The caller asks for a half-open time span such as `[0, 1)`. The pattern returns
all events that overlap that span. A successful empty result means silence.
If a time transform or event boundary exceeds the rational range, the query
raises `QueryError::TimeOverflow`.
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
  let arc = @time.Span(@time.Rational(end_ - 1L, 1L), @time.Rational(end_, 1L))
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

  let first_cycle = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  assert_true(first_cycle.length() == @time.Rational::from_int(1))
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
[allocation measurements](https://github.com/dowdiness/moondsp/blob/main/docs/performance/2026-10-02-pattern-allocation-summary.md#initial-batch).

`sequence` prepares immutable slot indices and rational bounds when constructed.
Queries translate those bounds into the current cycle and reuse the complete
slot's `[0,1)` child-query span; event-part clipping still uses the requested
query span. `whole_cycles` advances to the cycle end it already computed.
The [follow-up findings](https://github.com/dowdiness/moondsp/blob/main/docs/performance/2026-10-02-pattern-allocation-summary.md#follow-up-loop)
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
  let cycle = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  let events = pat.query(cycle)

  assert_eq(events.length(), 3)
  assert_eq(events.map(event => event.value), ["a", "b", "c"])
  assert_true(events[0].part.length() == @time.Rational(1L, 3L))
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
  let notes = @pattern.Pat::pure(@pattern.ControlMap::single(Note, 60.0))
  let drums = @pattern.Pat::pure(@pattern.ControlMap::single(Note, 36.0))
  let cycle = @time.Span(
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

Use `Pat::pure(ControlMap::single(...).set(...))` to put several controls on
one event. Controls that follow their own timing over a score pattern, such as
`.gain("0.3 0.6")`, are compiled in [`score/`](../score/) using `pattern`'s
control-signal algebra (ADR-0019).

```mbt check
///|
test "Pat::pure carries a ControlMap on one event" {
  let cycle = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  let events = @pattern.Pat::pure(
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
positive factor), `@rhythm.Rhythm` (1 to 128 steps),
`Probability`, `@time.CycleCount` (positive), and `WeightedSlots`.
Parse each parameter where the value enters, before using it in a pattern.

```mbt nocheck
///|
let twice = pat.fast(@pattern.TimeScale(@time.Rational::from_int(2)))
```

`filter_map` changes or removes event values without defining new timing.
`Pat::silence()` returns no events.

## Control patterns

Build `Pat[ControlMap]` values from the generic `Pat` constructors and `ControlMap`:

- `Pat::pure(ControlMap::single(key, value))` creates a discrete scalar control.
- `Pat::continuous(f, period?)` passes `SignalTime` to a function producing any continuous value (including a `ControlMap`).

The pattern package only carries these values. Which sound an event plays is
not a control: score events (`@score.ScoreEvent`) carry it beside their
controls. A scheduler or host decides how a control maps to a DSP parameter.

## Continuous signals and control traces

Continuous callbacks receive a `SignalTime` with an integer `cycle`, a rational
`phase` in `[0,1)`, and a `before` flag for the left limit. Read `phase`
directly for periodic waveforms. At a boundary, `before` with zero phase
denotes the end of the preceding cycle. `to_double()` approximates elapsed time
for controls that depend on the entire position.

`ControlTrace` evaluates a compiled control bus at exact rational time via
`value_at(t)` and `value_before(t)` (raising `TimeOverflow` when exact time
cannot be represented), and reports periodicity via `period()`, `change_end()`,
and `tail_period()`.

## Package boundary

`pattern` depends on `identity` for source/culprit IDs, but remains
independent of the DSP layers. It can be used as a standalone timing and event
library.

- [Live-coding cookbook](https://github.com/dowdiness/moondsp/blob/main/docs/guides/live-coding-cookbook.md) — use patterns
  in the browser editor.
- [Mini notation reference](https://github.com/dowdiness/moondsp/blob/main/docs/mini-notation.md) — text syntax that lowers
  into this package.
- [Pattern algebra design note](https://github.com/dowdiness/moondsp/blob/main/docs/pattern-algebra.md) — overlay, value
  mapping, and future algebra choices.
