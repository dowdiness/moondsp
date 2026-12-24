///|
fn time_bench_rationals() -> Array[@time.Rational] {
  [
    for i in 0..<128 => {
      @time.Rational(
        (i * 7919 % 100003 - 50001).to_int64(),
        (i * 3571 % 997 + 1).to_int64(),
      )
    }
  ]
}

///|
test "bench/pattern-time/rational-identities" (b : @bench.T) {
  let values = time_bench_rationals()
  let other_values = [
    for i in 0..<values.length() => {
      @time.Rational(
        (i * 4567 % 997 + 1).to_int64(),
        (i * 1237 % 991 + 1).to_int64(),
      )
    }
  ]
  let zeros = [ for _ in 0..<values.length() => @time.Rational::from_int(0) ]
  let ones = [ for _ in 0..<values.length() => @time.Rational::from_int(1) ]

  b.bench(name="add_zero", fn() {
    let mut checksum = 0L
    for i in 0..<values.length() {
      let value = values[i] + zeros[i]
      checksum += value.numerator() + value.denominator()
    }
    b.keep(checksum)
  })
  b.bench(name="sub_zero", fn() {
    let mut checksum = 0L
    for i in 0..<values.length() {
      let value = values[i] - zeros[i]
      checksum += value.numerator() + value.denominator()
    }
    b.keep(checksum)
  })
  b.bench(name="mul_positive_one", fn() {
    let mut checksum = 0L
    for i in 0..<values.length() {
      let value = values[i] * ones[i]
      checksum += value.numerator() + value.denominator()
    }
    b.keep(checksum)
  })
  b.bench(name="div_positive_one", fn() {
    let mut checksum = 0L
    for i in 0..<values.length() {
      let value = values[i] / ones[i]
      checksum += value.numerator() + value.denominator()
    }
    b.keep(checksum)
  })
  b.bench(name="add_non_identity", fn() {
    let mut checksum = 0L
    for i in 0..<values.length() {
      let value = values[i] + other_values[i]
      checksum += value.numerator() + value.denominator()
    }
    b.keep(checksum)
  })
  b.bench(name="mul_non_identity", fn() {
    let mut checksum = 0L
    for i in 0..<values.length() {
      let value = values[i] * other_values[i]
      checksum += value.numerator() + value.denominator()
    }
    b.keep(checksum)
  })
}

///|
test "bench/pattern-time/shift-intersection-identities" (b : @bench.T) {
  let spans = [
    for i in 0..<128 => {
      TimeSpan(
        @time.Rational((i * 17).to_int64(), 23L),
        @time.Rational((i * 17 + 11).to_int64(), 23L),
      )
    }
  ]
  let zero = @time.Rational::from_int(0)
  let offset = @time.Rational(7L, 13L)
  let events = [
    for i in 0..<spans.length() => {
      {
        whole: if i % 2 == 0 {
          Some(spans[i])
        } else {
          None
        },
        part: spans[i],
        value: i,
      }
    }
  ]
  let containers = [
    for i in 0..<spans.length() => {
      TimeSpan(
        @time.Rational((i * 17 - 1).to_int64(), 23L),
        @time.Rational((i * 17 + 12).to_int64(), 23L),
      )
    }
  ]
  let overlaps = [
    for i in 0..<spans.length() => {
      TimeSpan(
        @time.Rational((i * 17 + 5).to_int64(), 23L),
        @time.Rational((i * 17 + 15).to_int64(), 23L),
      )
    }
  ]

  b.bench(name="timespan_shift_zero", fn() {
    let mut checksum = 0L
    for span in spans {
      let shifted = try! span.shift(zero)
      checksum += shifted.begin.numerator() + shifted.end_.numerator()
    }
    b.keep(checksum)
  })
  b.bench(name="timespan_shift_nonzero", fn() {
    let mut checksum = 0L
    for span in spans {
      let shifted = try! span.shift(offset)
      checksum += shifted.begin.numerator() + shifted.end_.numerator()
    }
    b.keep(checksum)
  })
  b.bench(name="event_shift_zero", fn() {
    let mut checksum = 0L
    for event in events {
      let shifted = try! event.shift(zero)
      checksum += shifted.part.begin.numerator()
      match shifted.whole {
        Some(whole) => checksum += whole.end_.numerator()
        None => ()
      }
    }
    b.keep(checksum)
  })
  b.bench(name="event_shift_nonzero", fn() {
    let mut checksum = 0L
    for event in events {
      let shifted = try! event.shift(offset)
      checksum += shifted.part.begin.numerator()
      match shifted.whole {
        Some(whole) => checksum += whole.end_.numerator()
        None => ()
      }
    }
    b.keep(checksum)
  })
  b.bench(name="intersect_contained", fn() {
    let mut checksum = 0L
    for i in 0..<spans.length() {
      match spans[i].intersect(containers[i]) {
        Some(span) => checksum += span.begin.numerator() + span.end_.numerator()
        None => ()
      }
    }
    b.keep(checksum)
  })
  b.bench(name="intersect_partial_overlap", fn() {
    let mut checksum = 0L
    for i in 0..<spans.length() {
      match spans[i].intersect(overlaps[i]) {
        Some(span) => checksum += span.begin.numerator() + span.end_.numerator()
        None => ()
      }
    }
    b.keep(checksum)
  })
}
