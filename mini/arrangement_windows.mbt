///|
priv struct SweepPoint {
  time : @time.Rational
  delta : Int32
  part : Int32
}

///|
/// Visit the sweep timestamp and occurrence multiplicities at every potential
/// peak of a half-open query. A window of k periods plus r touches k copies of
/// each part and one per overlapping interval (start - r, end). This includes
/// the window straddling a seam when r = 0. Copies saturate at `max_copies`,
/// by default just above `CONSTRUCTION_LIMIT`. The view is valid during the call.
fn arrangement_windows(
  parts : Array[@pattern.TimeSpan],
  duration : @time.Rational,
  repeating : Bool,
  width : @time.Rational,
  last_start? : @time.Rational,
  max_copies~ : Int32 = CONSTRUCTION_LIMIT + 1,
  visit : (@time.Rational, ArrayView[Int32]) -> Unit,
) -> Unit raise SourceProblem {
  let zero = @time.Rational::from_int(0)
  let (copies, residual) = if repeating {
    guard duration.num > 0L && width.checked_div(duration) is Some(ratio) else {
      raise magnitude_limit_error()
    }
    let k = ratio.floor()
    guard duration.checked_mul(@time.Rational(k, 1L)) is Some(full) &&
      width.checked_sub(full) is Some(rest) else {
      raise magnitude_limit_error()
    }
    (k.min(max_copies.to_int64()).to_int(), rest)
  } else {
    (0, width)
  }
  let points : Array[SweepPoint] = []
  for part, span in parts {
    for lap in 0..<(if repeating { 2 } else { 1 }) {
      let shift = if lap == 0 { zero } else { duration }
      guard span.begin.checked_add(shift) is Some(start) &&
        span.end_.checked_add(shift) is Some(stop) else {
        raise magnitude_limit_error()
      }
      let open = if start <= residual {
        zero
      } else {
        guard start.checked_sub(residual) is Some(t) else {
          raise magnitude_limit_error()
        }
        t
      }
      // At an exact cut, a part belongs to the following window. A
      // part already inside the initial window is active even at zero.
      if last_start is Some(last) && start >= residual && open >= last {
        continue
      }
      points.push({ time: open, delta: 1, part, })
      points.push({ time: stop, delta: -1, part, })
    }
  }
  points.sort_by((a, b) => a.time.compare(b.time))
  let active = Array::make(parts.length(), copies)
  if copies > 0 && points.is_empty() {
    visit(zero, active[:])
  }
  let mut i = 0
  while i < points.length() {
    let at = points[i].time
    let mut entered = false
    // Batch ties. A part leaving at a cut never overlaps one entering there.
    while i < points.length() && points[i].time == at {
      let p = points[i]
      active[p.part] += p.delta
      entered = entered || p.delta > 0
      i += 1
    }
    if entered {
      // For positive residual width, `open = start - residual` is an open lower
      // bound: `[open, open + residual)` touches `start` only at its excluded
      // upper endpoint. Pick the midpoint to the next sweep event so `[t, t + width)`
      // genuinely intersects every active occurrence in `active`.
      let sample_at = if residual.num > 0L && i < points.length() {
        let next_at = match last_start {
          Some(last) if last < points[i].time => last
          _ => points[i].time
        }
        if next_at > at {
          match at.checked_add(next_at) {
            Some(sum) =>
              sum.checked_div(@time.Rational::from_int(2)).unwrap_or(at)
            None => at
          }
        } else {
          at
        }
      } else {
        at
      }
      visit(sample_at, active[:])
    }
  }
}

///|
/// Resolve a human-readable cycle interval for an active set of occurrences at
/// sweep timestamp `at`. When the active parts share a non-empty overlap span,
/// report that overlap (`cycles start..end`); when they only meet across a
/// seam or repeat boundary, report `[at, at + width)`.
fn peak_cycle_window(
  spans : Array[@pattern.TimeSpan],
  active : ArrayView[Int32],
  at : @time.Rational,
  width : @time.Rational,
) -> CycleWindow {
  let mut overlap_start : @time.Rational? = None
  let mut overlap_end : @time.Rational? = None
  for i, count in active {
    if count > 0 {
      let span = spans[i]
      overlap_start = match overlap_start {
        None => Some(span.begin)
        Some(prev) => Some(if span.begin > prev { span.begin } else { prev })
      }
      overlap_end = match overlap_end {
        None => Some(span.end_)
        Some(prev) => Some(if span.end_ < prev { span.end_ } else { prev })
      }
    }
  }
  match (overlap_start, overlap_end) {
    (Some(start), Some(end)) if start < end => CycleWindow(start~, end~)
    _ => {
      let end = at.checked_add(width).unwrap_or(at)
      CycleWindow(start=at, end~)
    }
  }
}

///|
/// Running peak measurement for one metric across swept arrangement windows.
priv struct PeakWindow[T] {
  value : T
  at : @time.Rational
  active : FixedArray[Int32]
}

///|
fn[T] PeakWindow::empty(zero : T) -> PeakWindow[T] {
  { value: zero, at: @time.Rational::from_int(0), active: [], }
}

///|
fn[T : Compare] PeakWindow::record(
  self : PeakWindow[T],
  value : T,
  at : @time.Rational,
  counts : ArrayView[Int32],
) -> PeakWindow[T] {
  if value > self.value {
    { value, at, active: FixedArray::makei(counts.length(), i => counts[i]), }
  } else {
    self
  }
}
