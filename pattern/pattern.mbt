///|
/// A pattern query together with an explicit execution shape.
///
/// `Overlay` is reserved for the raw overlay constructor.  Every operation
/// that owns a query closure uses `Opaque`, even when it keeps authored child
/// projections for `entries()`.  This makes normalization structural instead
/// of guessing from a member array.
priv enum PatBody[A] {
  Silence
  Opaque(Array[Pat[A]])
  Overlay(Array[Pat[A]])
}

///|
/// Entry metadata is deliberately independent from the execution body.
///
/// A material groups one clock. An addressed material also carries its entry
/// address, which document lowering derives from node IDs. Both prevent raw
/// normalization from erasing their authored boundary.
priv enum EntryScope {
  Anonymous
  Material
  Addressed(String)
}

///|
priv struct PatMetadata {
  period : Period?
  repeat : Repeat
  scope : EntryScope
  content : String
}

///|
/// An exact query cannot represent an intermediate time or event boundary.
/// A successful query may still be silent.
#derive(Eq, Debug)
pub(all) suberror QueryError {
  TimeOverflow
}

///|
/// A musical-time query with authored entry metadata. An entry cycle does not
/// imply that event values repeat: transformations can vary between cycles.
pub struct Pat[A] {
  priv append : (@time.Span, Array[Event[A]]) -> Unit raise QueryError
  priv body : PatBody[A]
  priv metadata : PatMetadata
}

///|
fn[A] make_pat(
  append : (@time.Span, Array[Event[A]]) -> Unit raise QueryError,
  period : Period?,
  body : PatBody[A],
  scope : EntryScope,
  content : String,
  repeat~ : Repeat,
) -> Pat[A] {
  { append, body, metadata: { period, repeat, scope, content, }, }
}

///|
fn[A, B] Pat::transform_children(
  self : Pat[A],
  f : (Pat[A]) -> Pat[B],
) -> Array[Pat[B]] {
  match self.body {
    Silence => []
    Opaque(children) => children.map(f)
    Overlay(children) => children.map(f)
  }
}

///|
/// Map event payloads without changing query spans or authored metadata.
/// Child bodies are mapped recursively while preserving their shape.
fn[A, B] Pat::map_payload(self : Pat[A], f : (A) -> B) -> Pat[B] {
  if self.body is Silence {
    return make_pat(
      fn(_arc, _out) { () },
      self.metadata.period,
      Silence,
      self.metadata.scope,
      self.metadata.content,
      repeat=self.metadata.repeat,
    )
  }
  let body : PatBody[B] = match self.body {
    Silence => Silence
    Opaque(children) => Opaque(children.map(child => child.map_payload(f)))
    Overlay(children) => Overlay(children.map(child => child.map_payload(f)))
  }
  let scratch : Array[Event[A]] = []
  make_pat(
    (arc, out) => {
      let base = scratch.length()
      self.query_into(arc, scratch)
      let end = scratch.length()
      for i in base..<end {
        let ev = scratch[i]
        out.push({ whole: ev.whole, part: ev.part, value: f(ev.value), })
      }
      scratch.truncate(base)
    },
    self.metadata.period,
    body,
    self.metadata.scope,
    self.metadata.content,
    repeat=self.metadata.repeat,
  )
}

///|
/// Same-type payload map that transforms events in place inside `out`,
/// avoiding an intermediate scratch buffer and element copy.
fn[A] Pat::map_payload_in_place(self : Pat[A], f : (A) -> A) -> Pat[A] {
  if self.body is Silence {
    return self
  }
  let body : PatBody[A] = match self.body {
    Silence => Silence
    Opaque(children) =>
      Opaque(children.map(child => child.map_payload_in_place(f)))
    Overlay(children) =>
      Overlay(children.map(child => child.map_payload_in_place(f)))
  }
  make_pat(
    (arc, out) => {
      let base = out.length()
      self.query_into(arc, out)
      for i in base..<out.length() {
        let ev = out[i]
        out[i] = { whole: ev.whole, part: ev.part, value: f(ev.value), }
      }
    },
    self.metadata.period,
    body,
    self.metadata.scope,
    self.metadata.content,
    repeat=self.metadata.repeat,
  )
}

///|
/// Construct a custom musical-time source with one-cycle entries. The query
/// must be deterministic for a given span. Propagate `TimeOverflow` when
/// an exact event boundary cannot be represented.
pub fn[A] Pat::from_query(
  query : (@time.Span) -> Array[Event[A]] raise QueryError,
) -> Pat[A] {
  make_pat(
    (arc, out) => {
      for ev in query(arc) {
        out.push(ev)
      }
    },
    Some(Period::one()),
    Opaque([]),
    Anonymous,
    "",
    repeat=Repeat::steady().varying(),
  )
}

///|
pub fn[A] Pat::silence() -> Pat[A] {
  make_pat(
    fn(_arc, _out) { () },
    Some(Period::one()),
    Silence,
    Anonymous,
    "silence",
    repeat=Repeat::every(Period::one()),
  )
}

///|
/// One `value` per cycle. `content` describes the value for playback
/// entries; equal content must mean an equal value. Without it, the content
/// is unknown, and no other pattern has the same content.
pub fn[A] Pat::pure(value : A, content~ : String = "") -> Pat[A] {
  make_pat(
    (arc, out) => {
      let mut cycle_n = arc.start.floor()
      while arc.end > @time.Rational::from_int64(cycle_n) {
        let next_cycle = cycle_n + 1L
        let whole = @time.Span(
          @time.Rational(cycle_n, 1L),
          @time.Rational(next_cycle, 1L),
        )
        if whole.overlap(arc) is Some(part) {
          out.push({ whole: Some(whole), part, value, })
        }
        cycle_n = next_cycle
      }
    },
    Some(Period::one()),
    Opaque([]),
    Anonymous,
    content,
    repeat=Repeat::every(Period::one()),
  )
}

///|
/// Append events overlapping `arc`. On error, `out` retains its original
/// contents even when earlier layers or pieces have already emitted events.
pub fn[A] Pat::query_into(
  self : Pat[A],
  arc : @time.Span,
  out : Array[Event[A]],
) -> Unit raise QueryError {
  probe_query_opened(arc)
  let before = out.length()
  defer probe_query_closed(out.length() - before)
  errdefer out.truncate(before)
  (self.append)(arc, out)
}

///|
/// All events overlapping the half-open span, or `TimeOverflow` if exact
/// evaluation fails. An empty array means the query succeeded.
pub fn[A] Pat::query(
  self : Pat[A],
  arc : @time.Span,
) -> Array[Event[A]] raise QueryError {
  let out : Array[Event[A]] = []
  self.query_into(arc, out)
  out
}

///|
/// The inner pattern sees time `scale` times faster; its events come back on
/// the caller's clock (`TimeMap::Affine`).
pub fn[A] Pat::fast(self : Pat[A], scale : TimeScale) -> Pat[A] {
  let map = TimeMap::scaled(scale)
  guard !(self.body is Silence) else {
    return make_pat(
      self.append,
      map.period(self.metadata.period),
      Silence,
      self.metadata.scope,
      self.metadata.content,
      repeat=map.repeat(self.metadata.repeat),
    )
  }
  let inner = [self]
  let children = self.transform_children(p => p.fast(scale))
  make_pat(
    (arc, out) => map.query_into(inner, arc, out),
    map.period(self.metadata.period),
    Opaque(children),
    self.metadata.scope,
    transformed_signature(
      self.entry_signature(),
      "fast:\{scale.factor.numerator}:\{scale.factor.denominator}",
    ),
    repeat=map.repeat(self.metadata.repeat),
  )
}

///|
pub fn[A] Pat::slow(self : Pat[A], scale : TimeScale) -> Pat[A] {
  self.fast(scale.inverse())
}

///|
pub fn[A] Pat::rev(self : Pat[A]) -> Pat[A] {
  guard !(self.body is Silence) else { return self }
  let inner = [self]
  let children = self.transform_children(p => p.rev())
  let map = TimeMap::MirrorCycles
  make_pat(
    (arc, out) => map.query_into(inner, arc, out),
    map.period(self.metadata.period),
    Opaque(children),
    self.metadata.scope,
    transformed_signature(self.entry_signature(), "rev"),
    repeat=map.repeat(self.metadata.repeat),
  )
}

///|
/// Rotate `self` left by `(cycle mod n) / n` on each cycle `cycle`, cycling
/// through all `n` shifts over `n` cycles. On each cycle `c`, outer time
/// `t ∈ [c, c + 1)` queries inner time `t + (c mod n) / n`.
pub fn[A] Pat::iter(self : Pat[A], cycles : @time.CycleCount) -> Pat[A] {
  guard TimeMap::rotate(cycles) is Some(map) && !(self.body is Silence) else {
    return self
  }
  let n = cycles.count
  let inner = [self]
  let children = self.transform_children(p => p.iter(cycles))
  make_pat(
    (arc, out) => map.query_into(inner, arc, out),
    map.period(self.metadata.period),
    Opaque(children),
    self.metadata.scope,
    transformed_signature(self.entry_signature(), "iter:\{n}"),
    repeat=map.repeat(self.metadata.repeat),
  )
}

///|
/// Shift `self` later by `delta` cycles (`child_t = t - delta`).
/// A negative `delta` shifts earlier; `0` returns `self` unchanged.
pub fn[A] Pat::late(self : Pat[A], delta : @time.Rational) -> Pat[A] {
  if delta.is_zero() {
    return self
  }
  let map = TimeMap::shifted(delta)
  let period = map.period(self.metadata.period)
  let repeat = map.repeat(self.metadata.repeat)
  if self.body is Silence {
    return make_pat(
      self.append,
      period,
      Silence,
      self.metadata.scope,
      self.metadata.content,
      repeat~,
    )
  }
  let inner = [self]
  let children = self.transform_children(p => p.late(delta))
  make_pat(
    (arc, out) => map.query_into(inner, arc, out),
    period,
    Opaque(children),
    self.metadata.scope,
    transformed_signature(
      self.entry_signature(),
      "shift:\{delta.numerator}/\{delta.denominator}",
    ),
    repeat~,
  )
}

///|
/// Shift `self` earlier by `delta` cycles (`child_t = t + delta`).
pub fn[A] Pat::early(
  self : Pat[A],
  delta : @time.Rational,
) -> Pat[A] raise @time.RationalError {
  self.late(delta.neg_checked())
}

///|
/// Repeat the contiguous cycle window `[start, start + cycles)` of `self`.
/// On output cycle `c`, queries child cycle `start + (c mod cycles)`.
pub fn[A] Pat::loop_cycle(self : Pat[A], span : @time.CycleLoop) -> Pat[A] {
  let map = TimeMap::LoopCycles(span)
  let period = map.period(self.metadata.period)
  let repeat = map.repeat(self.metadata.repeat)
  if self.body is Silence {
    return make_pat(
      self.append,
      period,
      Silence,
      self.metadata.scope,
      self.metadata.content,
      repeat~,
    )
  }
  let inner = [self]
  let children = self.transform_children(p => p.loop_cycle(span))
  make_pat(
    (arc, out) => map.query_into(inner, arc, out),
    period,
    Opaque(children),
    self.metadata.scope,
    transformed_signature(
      self.entry_signature(),
      "loopCycle:\{span.start}:\{span.cycles.count}",
    ),
    repeat~,
  )
}

///|
/// Rearrange `scramble.slots` equal subdivisions of each cycle at random,
/// jumping each slot with `scramble.probability` driven by `scramble.seed`.
pub fn[A] Pat::scramble(self : Pat[A], scramble : Scramble) -> Pat[A] {
  let map = TimeMap::ScrambleSlots(scramble)
  let period = map.period(self.metadata.period)
  let repeat = if scramble.is_identity() {
    self.metadata.repeat
  } else {
    self.metadata.repeat.varying()
  }
  if self.body is Silence {
    return make_pat(
      self.append,
      period,
      Silence,
      self.metadata.scope,
      self.metadata.content,
      repeat~,
    )
  }
  let inner = [self]
  let children = self.transform_children(p => p.scramble(scramble))
  make_pat(
    (arc, out) => map.query_into(inner, arc, out),
    period,
    Opaque(children),
    self.metadata.scope,
    transformed_signature(
      self.entry_signature(),
      "scramble:\{scramble.slots}:\{scramble.probability.value()}:\{scramble.seed}",
    ),
    repeat~,
  )
}
