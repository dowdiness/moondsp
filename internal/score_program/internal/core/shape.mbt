///|
pub fn is_song(p : Program) -> Bool {
  p.image[14] != 0
}

///|
fn duration(p : Program) -> @time.Rational {
  let i = p.image[15]
  @time.Rational(image_score_i64(p.image, i), image_score_i64(p.image, i + 2))
}

///|
pub fn finite_end(p : Program) -> @time.Rational? {
  if p.image[14] == 1 {
    Some(duration(p))
  } else {
    None
  }
}

///|
/// Compare period >= max_window * milli / 1_000_000. The reduced window
/// factors are bounded by 65536 * 1_000_000 and 384000 * 240000.
fn repeat_ceiling(n : Int64, d : Int64, width : Int64, grid : Int64) -> Int32 {
  let scale = grid * 1000000L
  let high = @clock_grid.wide_high(n, scale)
  let low = (n * scale).reinterpret_as_uint64()
  let mut lo = 0
  let mut hi = 1000001
  while hi - lo > 1 {
    let mid = (lo + hi) / 2
    let span = width * mid.to_int64()
    let other = @clock_grid.wide_high(d, span)
    if high > other ||
      (high == other && low >= (d * span).reinterpret_as_uint64()) {
      lo = mid
    } else {
      hi = mid
    }
  }
  lo
}

///|
pub fn first_part(p : Program) -> @time.Rational? {
  if !is_song(p) {
    return None
  }
  let mut first = duration(p)
  for index in 0..<p.count {
    let i = p.table + 7 + p.count + 10 * index
    let t = @time.Rational(
      image_score_i64(p.image, i),
      image_score_i64(p.image, i + 2),
    )
    if t < first {
      first = t
    }
  }
  Some(first)
}
