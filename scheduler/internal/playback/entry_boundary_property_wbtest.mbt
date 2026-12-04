///|
fn quarter(raw : Int32, limit : Int32) -> @pattern.Rational {
  @pattern.Rational(((raw & 0x7fffffff) % limit).to_int64(), 4L)
}

///|
fn boundary_case(
  codes : (Int32, Int32, Int32, Int32, Int32),
) -> (EntrySpec, @pattern.Rational, @pattern.Rational) {
  let (a, b, c, d, e) = codes
  let periods = [
    @pattern.Rational(1L, 2L),
    @pattern.Rational::from_int(1),
    @pattern.Rational(3L, 2L),
    @pattern.Rational::from_int(4),
  ].map(p => @pattern.Period::new(p).unwrap())
  let period = periods[(a & 0x7fffffff) % periods.length()]
  let start = quarter(b, 17)
  let origin = start - quarter(c, 9)
  let now = quarter(d, 49)
  let end_ = start + @pattern.Rational::from_int(1) + quarter(e / 3, 33)
  let clock : EntryClock = match (e & 0x7fffffff) % 3 {
    0 => Loops(period)
    1 => RepeatsUntil(period, end_)
    _ => Once(end_)
  }
  let source : EntryContent = {
    entered: _ => None,
    query_sourced: (_, _, _) => [],
  }
  let body : @pattern.Pat[@score.ScoreEvent] = @pattern.Pat::silence()
  (EntrySpec(id="entry", body~, start~, clock~, source~), origin, now)
}

///|
test "an edit replaces an entry at its start or its first period boundary from now, before it ends" {
  @qc.quick_check_fn(
    fn(codes : (Int32, Int32, Int32, Int32, Int32)) {
      let (spec, origin, now) = boundary_case(codes)
      let period = match spec.clock {
        Loops(period) | RepeatsUntil(period, _) => Some(period.cycles())
        Once(_) => None
      }
      let candidate = if now <= spec.start {
        Some(spec.start)
      } else {
        period.bind(period => {
          (-400)
          .until(400)
          .map(k => origin + period * @pattern.Rational::from_int(k))
          .filter(time => time >= now)
          .fold(init=None, (first : @pattern.Rational?, time) => {
            match first {
              Some(first) if first <= time => Some(first)
              _ => Some(time)
            }
          })
        })
      }
      let expected = match (candidate, spec.clock.end_()) {
        (Some(due), Some(end_)) if due >= end_ => None
        _ => candidate
      }
      next_entry(spec, origin, now) == expected
    },
    max_success=1000,
  )
}
