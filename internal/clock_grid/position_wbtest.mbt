///|
test "a signed translation normalizes the phase and is reversible" {
  let t = Position()
  for d in 1L..<=11L {
    for n in -12L..<=12L {
      for scale in 1L..<=9L {
        for offset in -10L..<=10L {
          t.from_tick(n, d)
          let original = (t.cycle, t.num, t.den)
          assert_true(t.try_shift(offset, scale, subtract=false))
          let expected = n * scale + offset * d
          assert_true(t.num >= 0L && t.num < t.den)
          assert_eq(gcd(t.num, t.den), 1L)
          assert_eq(t.numerator() * (scale * d), expected * t.den)
          assert_true(t.try_shift(offset, scale, subtract=true))
          assert_eq((t.cycle, t.num, t.den), original)
        }
      }
    }
  }
}

///|
test "a fractional rate may leave the signed numerator range and come back" {
  let t = Position()
  t.from_tick(7686082L * 128L * 120001L + 128L * 120001L, 11520000000L)
  let original = (t.cycle, t.num, t.den)
  assert_true(
    t.try_change_rate(
      rate_num=9999997L,
      rate_den=10000000L,
      offset=0L,
      anchor=0L,
    ),
  )
  assert_false(t.fits_fraction())
  assert_eq(t.cycle, 10248L)
  assert_true(
    t.try_change_rate(
      rate_num=10000000L,
      rate_den=9999997L,
      offset=0L,
      anchor=0L,
    ),
  )
  assert_true(t.fits_fraction())
  assert_eq((t.cycle, t.num, t.den), original)
}

///|
test "failed maps and translations leave the register unchanged" {
  let t = Position()
  t.set_fraction(MAX_TIME, 1L)
  assert_false(t.try_mirror(anchor=MAX_TIME))
  assert_false(
    t.try_change_rate(rate_num=2L, rate_den=1L, offset=0L, anchor=0L),
  )
  assert_false(t.try_shift(1L, 1L, subtract=false))
  assert_eq((t.cycle, t.num, t.den), (MAX_TIME, 0L, 1L))
  t.set_fraction(MIN_TIME, 1L)
  assert_false(t.try_shift(1L, 1L, subtract=true))
  assert_false(
    t.try_change_rate(rate_num=1L, rate_den=1L, offset=1L, anchor=MAX_TIME),
  )
  assert_eq((t.cycle, t.num, t.den), (MIN_TIME, 0L, 1L))
  t.set_fraction(1L, MAX_TIME)
  assert_false(
    t.try_change_rate(rate_num=1L, rate_den=2L, offset=0L, anchor=0L),
  )
  assert_false(t.try_shift(1L, 2L, subtract=false))
  assert_eq((t.cycle, t.num, t.den), (0L, 1L, MAX_TIME))
}

///|
test "negative floor and the left limit at an integer are distinct" {
  let t = Position()
  t.from_tick(-21L, 6L)
  assert_eq((t.cycle, t.num, t.den), (-4L, 1L, 2L))
  assert_eq(t.within(3L), 2.5)
  assert_true(t.try_shift(1L, 2L, subtract=false))
  assert_eq((t.cycle_at(After), t.phase_at(After)), (-3L, 0L))
  assert_eq((t.cycle_at(Before), t.phase_at(Before)), (-4L, 1L))
  for d in [1L, 3L, 5L, MAX_TIME] {
    t.from_tick(MIN_TIME, d)
    assert_true(t.fits_fraction())
    assert_eq(t.numerator(), MIN_TIME)
  }
}

///|
test "reflection is exactly one minus the phase around its anchor" {
  let t = Position()
  t.set_fraction(-5L, 3L)
  assert_true(t.try_mirror(anchor=-2L))
  assert_eq((t.cycle, t.num, t.den), (-2L, 2L, 3L))
  // No decreasing map can silently turn into a reflection.
  assert_false(
    t.try_change_rate(rate_num=-1L, rate_den=1L, offset=1L, anchor=-2L),
  )
  assert_false(
    t.try_change_rate(rate_num=-1L, rate_den=2L, offset=1L, anchor=-2L),
  )
  assert_false(
    t.try_change_rate(rate_num=-1L, rate_den=1L, offset=0L, anchor=-2L),
  )
  assert_eq((t.cycle, t.num, t.den), (-2L, 2L, 3L))
}

///|
test "reflection is an involution across negative and positive cycles" {
  let t = Position()
  for anchor in -4L..<=4L {
    for d in 1L..<=11L {
      for n in -40L..<=40L {
        t.from_tick(n, d)
        let old = (t.cycle, t.num, t.den)
        assert_true(t.try_mirror(anchor~))
        assert_eq(t.numerator() * d, ((2L * anchor + 1L) * d - n) * t.den)
        assert_true(t.try_mirror(anchor~))
        assert_eq((t.cycle, t.num, t.den), old)
      }
    }
  }
}

///|
test "the cycles since an earlier position are exact on any two grids" {
  let at = (cycle, num, den) => {
    let position = Position()
    position.set_cycle(cycle, num, den)
    position
  }
  assert_eq(at(3L, 1L, 4L).since(at(1L, 0L, 1L)), 2.25)
  assert_eq(at(3L, 1L, 4L).since(at(1L, 3L, 4L)), 1.5)
  assert_eq(at(3L, 1L, 4L).since(at(3L, 1L, 4L)), 0.0)
  assert_eq(at(3L, 1L, 4L).since(at(3L, 1L, 2L)), 0.0)
  assert_eq(at(-1L, 1L, 2L).since(at(-3L, 3L, 4L)), 1.75)
  // The common grid of these two, near 8.5e37, is far more than an `Int64` holds, and they
  // are 1 of it apart.
  let den = 9223372036854775807L
  let elapsed = at(0L, 1L, den - 1L).since(at(0L, 1L, den))
  assert_true((elapsed * 8.507059173023462e37 - 1.0).abs() < 1.0e-15)
}

///|
test "a part counts the cycles of its own turns" {
  // The cycles 3 and 4 of each 6.
  let turn = Turn::{ start: 3L, end: 5L, lap: 6L, }
  let own = [ for cycle in -3L..<12L => turn.own_cycle(cycle) ]
  // Between its turns it counts on, as for a note that still sounds.
  assert_eq(own, [-2, -1, 0, 1, 2, 3, 0, 1, 2, 3, 4, 5, 2, 3, 4])
}
