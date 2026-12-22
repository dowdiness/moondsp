///|
test "window peaks agree with direct overlap at cuts, between cuts and over several laps" {
  // Every nonempty pair of intervals on a four-tick grid. Sample half
  // ticks too, since both ends of the overlap condition are strict.
  let intervals = []
  for start in 0..<4 {
    for end_ in (start + 1)..<=4 {
      intervals.push((start, end_))
    }
  }
  for a in intervals {
    for b in intervals {
      let parts = [a, b]
      let spans = parts.map(part => {
        @pattern.TimeSpan(
          @time.Rational(part.0.to_int64(), 4L),
          @time.Rational(part.1.to_int64(), 4L),
        )
      })
      for repeat in [false, true] {
        for width in 1..<=14 {
          let mut expected = 0
          for t in 0..<8 {
            let mut work = 0
            for lap in 0..<(if repeat { 5 } else { 1 }) {
              for i, part in parts {
                if 8 * lap + 2 * part.0 < t + 2 * width &&
                  t < 8 * lap + 2 * part.1 {
                  work += if i == 0 { 2 } else { 3 }
                }
              }
            }
            expected = expected.max(work)
            // Limit the take to the end of this window. Its first block
            // may straddle several laps, with no later window at all.
            let mut bounded = 0
            arrangement_windows(
              spans,
              @time.Rational::from_int(1),
              repeat,
              @time.Rational(width.to_int64(), 4L),
              last_start=@time.Rational(t.to_int64(), 8L),
              (_, counts) => {
                bounded = bounded.max(2 * counts[0] + 3 * counts[1])
              },
            )
            assert_eq(bounded, expected)
          }
          let mut actual = 0
          arrangement_windows(
            spans,
            @time.Rational::from_int(1),
            repeat,
            @time.Rational(width.to_int64(), 4L),
            (_, counts) => actual = actual.max(2 * counts[0] + 3 * counts[1]),
          )
          assert_eq(actual, expected)
        }
      }
    }
  }
}
