///|
/// What a path of shifts and rates does to the time of a note that starts at a whole cycle on
/// the innermost clock. `seed` chooses the path.
fn start_through(steps : Array[(Int64, Int64, Bool)]) -> @time.Rational {
  let mut at = @time.Rational(1L, 1L)
  for i = steps.length() - 1; i >= 0; i = i - 1 {
    let (n, d, is_shift) = steps[i]
    let by = @time.Rational(n, d)
    at = if is_shift { at + by } else { at / by }
  }
  at
}

///|
test "the finest division holds for each note that went through shifts and rates" {
  let mut seed = 1U
  let next = (most : Int32) => {
    seed = seed * 1664525U + 1013904223U
    1L + ((seed >> 8) % most.reinterpret_as_uint()).to_int64()
  }
  let mut shared = 0
  for _ in 0..<2000 {
    let steps = Array::makei(next(6).to_int(), _ => {
      (next(12), next(12), next(3) > 1L)
    })
    let bounds = for step in steps; bounds = TimeBounds(1L) {
      let (n, d, is_shift) = step
      let g = @clock_grid.gcd(n, d)
      continue if is_shift {
          bounds.shifted(num=n / g, den=d / g)
        } else {
          bounds.scaled(num=n / g, den=d / g)
        }
    } nobreak {
      bounds
    }
    assert_true(start_through(steps).denominator <= bounds.finest_division)
    if bounds.shifts > 1L {
      shared += 1
    }
  }
  assert_true(shared > 200)
}

///|
test "shifts that follow each other need one grid, and a rate between them another" {
  let thousandth = TimeBounds(1L).shifted(num=1L, den=1000L)
  let more = thousandth.shifted(num=3L, den=1000L).shifted(num=7L, den=250L)
  assert_eq(more.finest_division, 1000L)
  assert_eq(more.shifted(num=1L, den=3L).finest_division, 3000L)
  let between = thousandth.scaled(num=3L, den=1L).shifted(num=1L, den=1000L)
  assert_eq(between.finest_division, 3000000L)
}
