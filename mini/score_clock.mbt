///|
/// Every reduced tick denominator divides grid. Growth also bounds the
/// denominators introduced by whole events, independently of the tick grid.
#valtype
priv struct ClockPath {
  grid : Int64
  growth : Int64
  offset : Int64
}

///|
const SCORE_GROWTH : Int64 = @build.SCORE_GROWTH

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
    raise magnitude_limit_error(
      used=grid.to_double(),
      source?=section.map(name => Section(name~)),
    )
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
  guard factor <= SCORE_GROWTH / self.growth else {
    raise magnitude_limit_error()
  }
  if factor == 1L {
    return self
  }
  let h = self.grid / @clock_grid.gcd(self.grid, n)
  guard h <= @build.BUS_MAX / (n + d) else { raise magnitude_limit_error() }
  let next_grid = h * d
  let next_offset = if self.offset == 0L || n <= d {
    self.offset
  } else {
    guard self.offset <= @build.BUS_MAX / n else {
      raise magnitude_limit_error()
    }
    (self.offset * n - 1L) / d + 1L
  }
  guard next_offset <= @build.BUS_MAX / next_grid else {
    raise magnitude_limit_error()
  }
  { grid: next_grid, growth: self.growth * factor, offset: next_offset, }
}

///|
fn ClockPath::child(
  self : ClockPath,
  w : FixedArray[Int32],
  p : Int32,
  i : Int32,
) -> ClockPath raise SourceProblem {
  match w[p] {
    @build.TAG_SIGNAL =>
      self.scaled(
        score_i64(w, p + @build.SIGNAL_RATE_NUM),
        score_i64(w, p + @build.SIGNAL_RATE_DEN),
      )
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
      guard n <= SCORE_GROWTH / self.growth else {
        raise magnitude_limit_error()
      }
      { ..self, growth: self.growth * n, }
    }
    @build.TAG_SCRAMBLE => {
      let n = w[p + 5].to_int64()
      self.scaled(n, n)
    }
    @build.TAG_SHIFT => {
      let shift_num = score_i64(w, p + 5)
      let shift_den = score_i64(w, p + 7)
      guard shift_den <= SCORE_GROWTH / self.growth else {
        raise magnitude_limit_error()
      }
      let next_grid = common_grid(self.grid, shift_den)
      let abs_num = shift_num.abs()
      guard abs_num >= 0L else { raise magnitude_limit_error() }
      let whole = abs_num / shift_den +
        (if abs_num % shift_den != 0L { 1L } else { 0L })
      guard self.offset <= @build.BUS_MAX - whole else {
        raise magnitude_limit_error()
      }
      let next_offset = self.offset + whole
      guard next_offset <= @build.BUS_MAX / next_grid else {
        raise magnitude_limit_error()
      }
      { grid: next_grid, growth: self.growth * shift_den, offset: next_offset, }
    }
    @build.TAG_LOOP_CYCLE => {
      // LoopCycle projects every parent cycle into [start, start + cycles),
      // so the parent's offset never propagates into the child.
      let bound = w[p + 5].to_int64() + w[p + 6].to_int64()
      guard bound <= @build.BUS_MAX / self.grid else {
        raise magnitude_limit_error()
      }
      guard bound <= @build.BUS_MAX / self.growth else {
        raise magnitude_limit_error()
      }
      { ..self, offset: bound, }
    }
    _ => self
  }
}
