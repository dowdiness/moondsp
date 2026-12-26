///|
/// Structural execution shape of a `Pat[A]`.
///
/// `Stack` lets nested `stack` / `+` calls flatten into a single loop and drop
/// `Silence` layers without wrapping extra query closures.
priv enum PatShape[A] {
  Silence
  Query
  Stack(Array[Pat[A]])
}

///|
/// An exact query cannot represent an intermediate time or event boundary.
/// A successful query may still be silent.
#derive(Eq, Debug)
pub(all) suberror QueryError {
  TimeOverflow
}

///|
/// A musical-time query with period and repetition metadata. A period does not
/// imply that event values repeat identically: combinators like `every` or
/// `degrade_by` can vary between cycles.
pub struct Pat[A] {
  priv append : (@time.Span, Array[Event[A]]) -> Unit raise QueryError
  priv shape : PatShape[A]
  priv period : Period?
  priv repeat : Repeat
}

///|
fn[A] make_pat(
  append : (@time.Span, Array[Event[A]]) -> Unit raise QueryError,
  period : Period?,
  shape : PatShape[A],
  repeat~ : Repeat,
) -> Pat[A] {
  { append, shape, period, repeat, }
}

///|
/// Construct a custom musical-time source. The query must be deterministic for
/// a given span and propagate `TimeOverflow` when an exact event boundary
/// cannot be represented.
///
/// When `period` is omitted, the pattern is treated as non-repeating across
/// cycles; when `period` is provided, the caller is responsible for ensuring
/// that `query` actually repeats with that cycle period.
pub fn[A] Pat::from_query(
  query : (@time.Span) -> Array[Event[A]] raise QueryError,
  period? : Period,
) -> Pat[A] {
  let repeat = match period {
    Some(p) => Repeat::every(p)
    None => Repeat::steady().varying()
  }
  make_pat(
    (arc, out) => {
      for ev in query(arc) {
        out.push(ev)
      }
    },
    Some(period.unwrap_or(Period::one())),
    Query,
    repeat~,
  )
}

///|
/// A continuous pattern sampled at the start of the queried part (`whole: None`).
///
/// When `period` is omitted, the pattern is treated as non-repeating across
/// cycles; when `period` is provided, the caller is responsible for ensuring
/// that `f` actually repeats with that cycle period.
pub fn[A] Pat::continuous(f : (SignalTime) -> A, period? : Period) -> Pat[A] {
  let repeat = match period {
    Some(p) => Repeat::every(p)
    None => Repeat::steady().varying()
  }
  make_pat(
    (arc, out) => {
      out.push({
        whole: None,
        part: arc,
        value: f(signal_time(position(arc.start), false)),
      })
    },
    Some(period.unwrap_or(Period::one())),
    Query,
    repeat~,
  )
}

///|
pub fn[A] Pat::silence() -> Pat[A] {
  make_pat(
    fn(_arc, _out) { () },
    Some(Period::one()),
    Silence,
    repeat=Repeat::every(Period::one()),
  )
}

///|
/// One `value` per cycle.
pub fn[A] Pat::pure(value : A) -> Pat[A] {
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
    Query,
    repeat=Repeat::every(Period::one()),
  )
}

///|
/// The structural cycle period of this pattern, when known.
pub fn[A] Pat::period(self : Pat[A]) -> Period? {
  self.period
}

///|
/// Whether this pattern is guaranteed to repeat identically every single cycle:
/// its period divides one cycle and no combinator varies across cycles (such as
/// `every(n, ...)` for `n > 1`, `degrade_by` with `0 < p < 1`, or an opaque
/// `Pat::from_query`).
pub fn[A] Pat::repeats_every_cycle(self : Pat[A]) -> Bool {
  self.repeat.from_start() is Some(p) && p.cycles().numerator == 1L
}

///|
/// Append events overlapping `arc`. On error, `out` retains its original
/// contents even when earlier layers or pieces have already emitted events.
pub fn[A] Pat::query_into(
  self : Pat[A],
  arc : @time.Span,
  out : Array[Event[A]],
) -> Unit raise QueryError {
  @query_metrics.enter_query(arc)
  let before = out.length()
  defer @query_metrics.leave_query(out.length() - before)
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
  guard !(self.shape is Silence) else {
    return make_pat(
      self.append,
      map.period(self.period),
      Silence,
      repeat=map.repeat(self.repeat),
    )
  }
  let inner = [self]
  make_pat(
    (arc, out) => map.query_into(inner, arc, out),
    map.period(self.period),
    Query,
    repeat=map.repeat(self.repeat),
  )
}

///|
pub fn[A] Pat::slow(self : Pat[A], scale : TimeScale) -> Pat[A] {
  self.fast(scale.inverse())
}

///|
pub fn[A] Pat::rev(self : Pat[A]) -> Pat[A] {
  guard !(self.shape is Silence) else { return self }
  let inner = [self]
  let map = TimeMap::MirrorCycles
  make_pat(
    (arc, out) => map.query_into(inner, arc, out),
    map.period(self.period),
    Query,
    repeat=map.repeat(self.repeat),
  )
}

///|
/// Rotate `self` left by `(cycle mod n) / n` on each cycle `cycle`, cycling
/// through all `n` shifts over `n` cycles. On each cycle `c`, outer time
/// `t ∈ [c, c + 1)` queries inner time `t + (c mod n) / n`.
pub fn[A] Pat::iter(self : Pat[A], cycles : @time.CycleCount) -> Pat[A] {
  guard TimeMap::rotate(cycles) is Some(map) && !(self.shape is Silence) else {
    return self
  }
  let inner = [self]
  make_pat(
    (arc, out) => map.query_into(inner, arc, out),
    map.period(self.period),
    Query,
    repeat=map.repeat(self.repeat),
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
  let period = map.period(self.period)
  let repeat = map.repeat(self.repeat)
  if self.shape is Silence {
    return make_pat(self.append, period, Silence, repeat~)
  }
  let inner = [self]
  make_pat(
    (arc, out) => map.query_into(inner, arc, out),
    period,
    Query,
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
  let period = map.period(self.period)
  let repeat = map.repeat(self.repeat)
  if self.shape is Silence {
    return make_pat(self.append, period, Silence, repeat~)
  }
  let inner = [self]
  make_pat(
    (arc, out) => map.query_into(inner, arc, out),
    period,
    Query,
    repeat~,
  )
}

///|
/// Rearrange `scramble.slots` equal subdivisions of each cycle at random,
/// jumping each slot with `scramble.probability` driven by `scramble.seed`.
pub fn[A] Pat::scramble(self : Pat[A], scramble : Scramble) -> Pat[A] {
  let map = TimeMap::ScrambleSlots(scramble)
  let period = map.period(self.period)
  let repeat = if scramble.is_identity() {
    self.repeat
  } else {
    self.repeat.varying()
  }
  if self.shape is Silence {
    return make_pat(self.append, period, Silence, repeat~)
  }
  let inner = [self]
  make_pat(
    (arc, out) => map.query_into(inner, arc, out),
    period,
    Query,
    repeat~,
  )
}
