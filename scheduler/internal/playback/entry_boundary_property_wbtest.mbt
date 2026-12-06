///|
fn quarter(raw : Int32, limit : Int32) -> @pattern.Rational {
  @pattern.Rational(((raw & 0x7fffffff) % limit).to_int64(), 4L)
}

///|
/// The first period boundary from `origin` at or after `now`, counted out.
fn first_boundary(
  origin : @pattern.Rational,
  period : @pattern.Rational,
  now : @pattern.Rational,
) -> @pattern.Rational? {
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
}

///|
fn silent_playback() -> @pattern.PlaybackPattern[@score.ScoreEvent] {
  (@pattern.PatternDoc::silence(
    id=@identity.PatternNodeId::from_string("silent"),
  )
  .lower()
  .looping() catch {
    _ => abort("silence lowers")
  })
  .unwrap()
  .playback()
}

///|
test "an edit replaces an entry at its start or its first period boundary from now, before it ends" {
  @qc.quick_check_fn(
    fn(codes : (Int32, Int32, Int32, Int32, Int32)) {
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
      let body : @pattern.Pat[@score.ScoreEvent] = @pattern.Pat::silence()
      let content = silent_playback()
      let occurrence = (clock : OccurrenceClock) => OccurrenceEntry::{
        key: "entry",
        body,
        start,
        clock,
        content,
        index: 0,
        section: @pattern.Placement(origin=zero),
        each: pattern_event,
      }
      let before_end = (due : @pattern.Rational?) => {
        match due {
          Some(due) if due >= end_ => None
          _ => due
        }
      }
      match (e & 0x7fffffff) % 3 {
        0 => {
          let spec = LoopEntry::{
            key: "entry",
            body,
            period,
            pattern: content,
            index: 0,
            delay: zero,
          }
          let origin = origin - start
          let expected = if now <= zero {
            Some(zero)
          } else {
            first_boundary(origin, period.cycles(), now)
          }
          Entry::next_entry(spec, origin, now) == expected
        }
        1 => {
          let expected = if now <= start {
            Some(start)
          } else {
            first_boundary(origin, period.cycles(), now)
          }
          Entry::next_entry(occurrence(Repeats(period, end_)), origin, now) ==
          before_end(expected)
        }
        _ => {
          let expected = if now <= start { Some(start) } else { None }
          Entry::next_entry(occurrence(Once(end_)), origin, now) ==
          before_end(expected)
        }
      }
    },
    max_success=1000,
  )
}
