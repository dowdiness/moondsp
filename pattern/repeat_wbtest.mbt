///|
#derive(Debug, Arbitrary, Shrink)
priv struct Raw {
  end : Int32
  kind : UInt32
  a : UInt32
  b : UInt32
  huge : Bool
}

///|
/// Halves and thirds of a cycle, never-ending changes, and periods whose
/// multiples overflow.
fn Raw::repeat(self : Raw) -> Repeat {
  let settles : Settling = if self.end % 7 == 0 {
    Never
  } else if self.end % 7 == 1 {
    Already
  } else {
    At(
      @time.Rational((self.end % 50).to_int64(), (self.a % 3U + 1U).to_int64()),
    )
  }
  let n = (self.a % 40U + 1U).to_int64()
  let cycles = @time.Rational(
    if self.huge {
      4611686018427387000L + n
    } else {
      n
    },
    (self.b % 6U + 1U).to_int64(),
  )
  let then : Continuation = match self.kind % 5U {
    0U => Steady
    1U => Varies
    _ => Repeats(Period(cycles) catch { _ => Period::one() })
  }
  { settles, then, }
}

///|
test "Repeat & Repeat is a commutative monoid, also past an overflow" {
  let mut overflowed = 0
  @qc.quick_check_fn(
    (raw : (Raw, Raw, Raw)) => {
      let (a, b, c) = (raw.0.repeat(), raw.1.repeat(), raw.2.repeat())
      if (a & b).then is Varies && !(a.then is Varies) && !(b.then is Varies) {
        overflowed += 1
      }
      (a & b) == (b & a) &&
      (a & (b & c)) == (a & b & c) &&
      (a & a) == a &&
      (a & Repeat::steady()) == a
    },
    max_success=5000,
  )
  assert_true(overflowed > 20)
}

///|
/// Stretching and moving two things together, or each by itself, is the same.
test "an affine map keeps Repeat & Repeat" {
  @qc.quick_check_fn(
    (raw : (Raw, Raw, UInt32, Int32)) => {
      let a = { ..raw.0, huge: false, }.repeat()
      let b = { ..raw.1, huge: false, }.repeat()
      let map = TimeMap::Affine({
        origin: @time.Rational((raw.3 % 9).to_int64(), 2L),
        rate: { factor: @time.Rational((raw.2 % 7U + 1U).to_int64(), 3L), },
      })
      map.repeat(a & b) == (map.repeat(a) & map.repeat(b)) &&
      map.repeat(Repeat::steady()) == Repeat::steady()
    },
    max_success=5000,
  )
}
