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
  repeat_period : Period?
  scope : EntryScope
  content : String
}

///|
/// A musical-time query with authored entry metadata. An entry cycle does not
/// imply that event values repeat: transformations can vary between cycles.
pub struct Pat[A] {
  query : (TimeSpan) -> Array[Event[A]]
  priv query_into : (TimeSpan, Array[Event[A]]) -> Unit
  priv body : PatBody[A]
  priv metadata : PatMetadata
}

///|
fn[A] make_pat(
  query_into : (TimeSpan, Array[Event[A]]) -> Unit,
  period : Period?,
  body : PatBody[A],
  scope : EntryScope,
  content : String,
  repeat_period~ : Period?,
) -> Pat[A] {
  {
    query: fn(arc) {
      let out : Array[Event[A]] = []
      query_into(arc, out)
      out
    },
    query_into,
    body,
    metadata: { period, repeat_period, scope, content, },
  }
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
      repeat_period=self.metadata.repeat_period,
    )
  }
  let body : PatBody[B] = match self.body {
    Silence => Silence
    Opaque(children) => Opaque(children.map(child => child.map_payload(f)))
    Overlay(children) => Overlay(children.map(child => child.map_payload(f)))
  }
  let scratch : Array[Event[A]] = []
  make_pat(
    fn(arc, out) {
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
    repeat_period=self.metadata.repeat_period,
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
    fn(arc, out) {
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
    repeat_period=self.metadata.repeat_period,
  )
}

///|
/// Construct a custom musical-time source with one-cycle entries. The query
/// must be deterministic for a given span. Use slow/fast to scale source time.
pub fn[A] Pat::from_query(query : (TimeSpan) -> Array[Event[A]]) -> Pat[A] {
  make_pat(
    fn(arc, out) {
      for ev in query(arc) {
        out.push(ev)
      }
    },
    Some(Period::one()),
    Opaque([]),
    Anonymous,
    "",
    repeat_period=None,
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
    repeat_period=Some(Period::one()),
  )
}

///|
/// One `value` per cycle. `content` describes the value for playback
/// entries; equal content must mean an equal value. Without it, the content
/// is unknown, and no other pattern has the same content.
pub fn[A] Pat::pure(value : A, content~ : String = "") -> Pat[A] {
  make_pat(
    fn(arc, out) {
      let mut cycle_n = arc.begin.floor()
      while arc.end_.compare_fraction(cycle_n, 1L) > 0 {
        if add_i64_overflows(cycle_n, 1L) {
          break
        }
        let next_cycle = cycle_n + 1L
        let whole = TimeSpan(
          @time.Rational(cycle_n, 1L),
          @time.Rational(next_cycle, 1L),
        )
        if whole.intersect(arc) is Some(part) {
          out.push({ whole: Some(whole), part, value, })
        }
        cycle_n = next_cycle
      }
    },
    Some(Period::one()),
    Opaque([]),
    Anonymous,
    content,
    repeat_period=Some(Period::one()),
  )
}

///|
/// Append events overlapping `arc` directly into `out`.
pub fn[A] Pat::query_into(
  self : Pat[A],
  arc : TimeSpan,
  out : Array[Event[A]],
) -> Unit {
  probe_query_opened(arc)
  let before = out.length()
  (self.query_into)(arc, out)
  probe_query_closed(out.length() - before)
}

///|
pub fn[A] Pat::query(self : Pat[A], arc : TimeSpan) -> Array[Event[A]] {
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
      self.query_into,
      map.period(self.metadata.period),
      Silence,
      self.metadata.scope,
      self.metadata.content,
      repeat_period=map.period(self.metadata.repeat_period),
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
      "fast:\{scale.factor.num}:\{scale.factor.den}",
    ),
    repeat_period=map.period(self.metadata.repeat_period),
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
    repeat_period=map.period(self.metadata.repeat_period),
  )
}

///|
/// Rotate `self` left by `(cycle mod n) / n` on each cycle `cycle`, cycling
/// through all `n` shifts over `n` cycles. On each cycle `c`, outer time
/// `t ∈ [c, c + 1)` queries inner time `t + (c mod n) / n`.
pub fn[A] Pat::iter(self : Pat[A], cycles : @time.CycleCount) -> Pat[A] {
  let n = cycles.count()
  guard n > 1 && !(self.body is Silence) else { return self }
  let inner = [self]
  let children = self.transform_children(p => p.iter(cycles))
  let map = TimeMap::RotateCycles(n)
  make_pat(
    (arc, out) => map.query_into(inner, arc, out),
    map.period(self.metadata.period),
    Opaque(children),
    self.metadata.scope,
    transformed_signature(self.entry_signature(), "iter:\{n}"),
    repeat_period=map.period(self.metadata.repeat_period),
  )
}
