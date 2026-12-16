///|
/// Every reduced tick denominator divides grid. Growth also bounds the
/// denominators introduced by whole events, independently of the tick grid.
priv struct ClockPath {
  grid : Int64
  growth : Int64
}

///|
const SCORE_GROWTH : Int64 = @build.SCORE_GROWTH

///|
fn clock_limit() -> SourceProblem {
  OverLimit(
    PatternExpansion({
      metric: Magnitude,
      measured: None,
      limit: playback_magnitude_limit,
      section: None,
      layer: None,
    }),
  )
}

///|
fn common_grid(a : Int64, b : Int64) -> Int64 raise SourceProblem {
  let h = a / @clock_grid.gcd(a, b)
  guard h <= @build.BUS_MAX / b else { raise magnitude_limit_error() }
  h * b
}

///|
/// Only one occurrence, and one lap if the song repeats, participate in
/// converting a tick to local time. Independent parts never share a grid.
fn placement_grid(
  start_den : Int64,
  end_den : Int64,
  repeat_den : Int64,
  section? : String,
) -> Int64 raise SourceProblem {
  let grid = common_grid(common_grid(start_den, end_den), repeat_den)
  guard grid <= SCORE_GROWTH else {
    raise magnitude_limit_error(measured=grid.to_double(), section?)
  }
  grid
}

///|
/// For a denominator dividing D, the uncancelled factor divides H = D/gcd(D,n).
/// Both terms in the phase sum fit together. On the inverse path the child
/// denominator divides H*d, so cancelling d recovers at most H again.
fn ClockPath::scaled(
  self : ClockPath,
  n : Int64,
  d : Int64,
) -> ClockPath raise SourceProblem {
  let factor = n.max(d)
  guard factor <= SCORE_GROWTH / self.growth else { raise clock_limit() }
  if factor == 1L {
    return self
  }
  let h = self.grid / @clock_grid.gcd(self.grid, n)
  guard h <= @build.BUS_MAX / (n + d) else { raise clock_limit() }
  { grid: h * d, growth: self.growth * factor, }
}

///|
fn ClockPath::child(
  self : ClockPath,
  w : FixedArray[Int32],
  p : Int32,
  i : Int32,
) -> ClockPath raise SourceProblem {
  match w[p] {
    9 => self.scaled(score_i64(w, p + 10), score_i64(w, p + 12))
    13 => self.scaled(w[p + 1].to_int64(), 1L)
    14 => {
      let ends = p + 4 + w[p + 1]
      let start = if i == 0 { 0 } else { w[ends + i - 1] }
      self.scaled(
        w[ends + w[p + 1] - 1].to_int64(),
        (w[ends + i] - start).to_int64(),
      )
    }
    15 => self.scaled(score_i64(w, p + 5), score_i64(w, p + 7))
    16 => self.scaled(score_i64(w, p + 7), score_i64(w, p + 5))
    18 => self.scaled(w[p + 2].to_int64(), 1L)
    26 => {
      let n = w[p + 5].to_int64()
      self.scaled(n, n)
    }
    27 => {
      // Only whole boundaries are subdivided. The child's tick window is unchanged.
      let n = w[p + 5].to_int64()
      guard n <= SCORE_GROWTH / self.growth else { raise clock_limit() }
      { ..self, growth: self.growth * n, }
    }
    _ => self
  }
}
