///|
test "bench/rational/construction" (b : @bench.T) {
  let small = Array::makei(128, index => {
    match index % 4 {
      0 | 2 => 0
      1 => 1
      _ => index - 64
    }
  })
  let general = Array::makei(128, index => index * 31 - 4096)
  let denominators = Array::makei(128, index => {
    let value = (index * 7 + 3).to_int64()
    if index % 2 == 0 {
      value
    } else {
      -value
    }
  })
  let fractions = Array::makei(128, index => {
    ((index * 13 + 5).to_int64(), (index * 17 + 9).to_int64())
  })
  b.bench(name="from_int_small", fn() {
    for value in small {
      b.keep(@time.Rational::from_int(value))
    }
  })
  b.bench(name="from_int_general", fn() {
    for value in general {
      b.keep(@time.Rational::from_int(value))
    }
  })
  b.bench(name="normalize_zero", fn() {
    for den in denominators {
      b.keep(@time.Rational(0L, den))
    }
  })
  b.bench(name="normalize_one", fn() {
    for den in denominators {
      b.keep(@time.Rational(den, den))
    }
  })
  b.bench(name="normalize_general", fn() {
    for pair in fractions {
      b.keep(@time.Rational(pair.0, pair.1))
    }
  })
}
