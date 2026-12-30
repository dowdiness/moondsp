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
/// the window straddling a seam when r = 0. Copies saturate at
/// `COST_LIMIT`, like any `Cost`. The view is valid during the call.
#internal(mini_lowering)
pub fn arrangement_windows(
  parts : Array[@time.Span],
  duration : @time.Rational,
  repeating : Bool,
  width : @time.Rational,
  last_start? : @time.Rational,
  visit : (@time.Rational, ArrayView[Int32]) -> Unit,
) -> Unit raise SongProblem {
  let zero = @time.Rational::from_int(0)
  let (copies, residual) = if repeating {
    guard duration.is_positive() else { raise magnitude_limit_error() }
    let ratio = width.div_checked(duration) catch {
      _ => raise magnitude_limit_error()
    }
    let k = ratio.floor()
    let rest = width.sub_checked(
      duration.mul_checked(@time.Rational::from_int64(k)),
    ) catch {
      _ => raise magnitude_limit_error()
    }
    (k.min(COST_LIMIT.to_int64()).to_int(), rest)
  } else {
    (0, width)
  }
  let points : Array[SweepPoint] = []
  for part, span in parts {
    for lap in 0..<(if repeating { 2 } else { 1 }) {
      let shift = if lap == 0 { zero } else { duration }
      let start = span.start.add_checked(shift) catch {
        _ => raise magnitude_limit_error()
      }
      let stop = span.end.add_checked(shift) catch {
        _ => raise magnitude_limit_error()
      }
      let open = if start <= residual {
        zero
      } else {
        start.sub_checked(residual) catch {
          _ => raise magnitude_limit_error()
        }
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
  points.sort_by((a, b) => Compare::compare(a.time, b.time))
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
      let sample_at = if residual.is_positive() && i < points.length() {
        let next_at = match last_start {
          Some(last) if last < points[i].time => last
          _ => points[i].time
        }
        if next_at > at {
          at.add_checked(next_at).div_checked(@time.Rational::from_int(2)) catch {
            _ => at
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
/// For each part, those that sound when it starts, itself among them. More
/// parts sound together only where one of them starts.
#internal(mini_lowering)
pub fn sounding_together(parts : Array[@time.Span]) -> Array[Array[Int32]] {
  parts.map(part => {
    [
      for i, other in parts if other.start <= part.start &&
      part.start < other.end => i
    ]
  })
}

///|
/// The largest sum of shares at any instant of one window. Parts that follow
/// one another divide the window's width between them, so what each spends in
/// proportion to its width is added only while they sound together.
#internal(mini_lowering)
pub fn most_together(
  together : Array[Array[Int32]],
  counts : ArrayView[Int32],
  share : (Int32) -> Double,
) -> Double {
  for i, uses in counts; most = 0.0 {
    if uses > 0 {
      let sum = together[i].fold(init=0.0, (sum, j) => {
        if counts[j] > 0 {
          sum + share(j)
        } else {
          sum
        }
      })
      continue most.max(sum)
    }
    continue most
  } nobreak {
    most
  }
}

///|
/// Resolve a human-readable cycle interval for an active set of occurrences at
/// sweep timestamp `at`. When the active parts share a non-empty overlap span,
/// report that overlap (`cycles start..end`); when they only meet across a
/// seam or repeat boundary, report `[at, at + width)`.
#internal(mini_lowering)
pub fn peak_cycle_window(
  spans : Array[@time.Span],
  active : ArrayView[Int32],
  at : @time.Rational,
  width : @time.Rational,
) -> @time.Span {
  let mut overlap_start : @time.Rational? = None
  let mut overlap_end : @time.Rational? = None
  for i, count in active {
    if count > 0 {
      let span = spans[i]
      overlap_start = match overlap_start {
        None => Some(span.start)
        Some(prev) => Some(if span.start > prev { span.start } else { prev })
      }
      overlap_end = match overlap_end {
        None => Some(span.end)
        Some(prev) => Some(if span.end < prev { span.end } else { prev })
      }
    }
  }
  match (overlap_start, overlap_end) {
    (Some(start), Some(end)) if start < end => @time.Span(start, end)
    _ => {
      let end = at.add_checked(width) catch { _ => at }
      @time.Span(at, end)
    }
  }
}

///|
/// Running peak measurement for one metric across swept arrangement windows.
#internal(mini_lowering)
pub(all) struct PeakWindow[T] {
  value : T
  at : @time.Rational
  active : FixedArray[Int32]
}

///|
#internal(mini_lowering)
pub fn[T] PeakWindow::empty(zero : T) -> PeakWindow[T] {
  { value: zero, at: @time.Rational::from_int(0), active: [], }
}

///|
#internal(mini_lowering)
pub fn[T : Compare] PeakWindow::record(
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
