///|
test "a calculation of two numbers" {
  let of = (calculation : @dsp.Calculation, a : Float, b : Float) => {
    calculation.of(a, b)
  }
  assert_eq(of(Multiply, 3.0, -0.5), -1.5)
  assert_eq(of(Divide, 3.0, 4.0), 0.75)
  assert_eq(of(Divide, 3.0, -4.0), -0.75)
  assert_eq(of(Max, -2.0, -3.0), -2.0)
  assert_eq(of(Max, 1.0, 5.0), 5.0)
  assert_eq(of(Min, -2.0, -3.0), -3.0)
  assert_eq(of(Min, 1.0, 5.0), 1.0)
}

///|
test "a divisor keeps away from 0 on its side" {
  let half = (b : Float) => @dsp.Calculation::Divide.of(0.5, b)
  // 0.5 / 0.001
  assert_eq(half(0.0), half(0.001))
  assert_eq(half(0.0001), half(0.001))
  assert_eq(half(-0.0001), half(-0.001))
  assert_true((half(0.0) - 500.0).abs() < 0.001)
  assert_true((half(-0.0001) + 500.0).abs() < 0.001)
  // What is farther is as written.
  assert_eq(half(0.002), (0.5 : Float) / 0.002)
}

///|
test "a run is the calculation at each of its samples and touches no other" {
  let a = @dsp.AudioBuffer::copy_of([1.0, -2.0, 3.0, 0.5, 9.0])
  let b = @dsp.AudioBuffer::copy_of([0.5, 4.0, 0.0, 0.5, 9.0])
  for calculation in [@dsp.Calculation::Multiply, Divide, Max, Min] {
    let output = @dsp.AudioBuffer::filled(5, init=7.0)
    calculation.run(a, b, output, 1, 4)
    assert_eq(output.get(0), 7.0)
    assert_eq(output.get(4), 7.0)
    for i in 1..<4 {
      assert_eq(output.get(i), calculation.of(a.get(i), b.get(i)))
    }
  }
}

///|
let infinity : Double = @double.infinity

///|
test "a range by hand" {
  let anything = @dsp.Range::anything()
  let range = (least, most) => @dsp.Range(least, most)
  assert_eq(range(-1, 2) + range(3, 5), range(2, 7))
  assert_eq(range(-1, 2) * range(3, 5), range(-5, 10))
  assert_eq(range(-2, -1) * range(-5, 3), range(-6, 10))
  // Nobody knows how loud it is, but it is silent.
  assert_eq(anything * @dsp.Range::only(0), range(0, 0))
  assert_eq(anything + range(1, 2), anything)
  assert_eq(@dsp.Range::of([3, -1, 2]), range(-1, 3))
  assert_eq(anything.max(@dsp.Range::only(0.25)), range(0.25, infinity))
  assert_eq(anything.max(range(-1, -1)).min(range(1, 1)), range(-1, 1))
  assert_eq(@dsp.Ago::range(range(1, 2)), range(0, 2))
  assert_eq(range(-3, 2).size(), 3)
  assert_eq(range(-3, 2).nearest(), 0)
  assert_eq(range(2, 3).nearest(), 2)
  assert_eq(range(-3, -2).nearest(), 2)
  let over = (a, b) => @dsp.Calculation::Divide.range(a, b)
  assert_eq(over(range(-1, 2), range(0.25, infinity)), range(-4, 8))
  assert_eq(over(range(1, 2), range(-4, -2)), range(-1, -0.25))
  assert_eq(over(range(1, 1), range(0, 2)), range(0.5, 1000))
  assert_eq(over(range(0, 1), range(-1, 1)), range(-1000, 1000))
  assert_eq(over(range(0, 1), range(-1, 0)), range(-1000, 1000))
}

///|
/// Four numbers of either sign, some nearer to 0 than a divisor may be, and two places
/// between them.
test "prop: what is calculated stays in the range that was said" {
  let number = (n : Int32) => {
    let whole = (n % 41).to_double()
    if n % 3 == 0 {
      whole / 40000.0
    } else {
      whole / 8.0
    }
  }
  let within = (range : @dsp.Range, x : Float) => {
    let far = 0.000001 * (1.0 + x.to_double().abs())
    x.to_double() >= range.least - far && x.to_double() <= range.most + far
  }
  @qc.quick_check_fn_error(
    (input : (Int32, Int32, Int32, Int32, (Int32, Int32))) => {
      let (p, q, r, s, (t, u)) = input
      let a = @dsp.Range::of([number(p), number(q)])
      let b = @dsp.Range::of([number(r), number(s)])
      let at = (range : @dsp.Range, place : Int32) => {
        let part = (place % 5).abs().to_double() / 4.0
        Float::from_double(range.least + (range.most - range.least) * part)
      }
      let (x, y) = (at(a, t), at(b, u))
      within(a + b, x + y) &&
      within(a * b, x * y) &&
      [@dsp.Calculation::Multiply, Divide, Max, Min].all(each => {
        within(each.range(a, b), each.of(x, y))
      })
    },
    max_success=2000,
  )
}

///|
test "what a calculation rests at is known by hand" {
  let known = (number : Float) => Some(number)
  for
    each in [
      (@dsp.Calculation::Multiply, known(0.0), None, known(0.0)),
      (Multiply, None, known(0.0), known(0.0)),
      (Multiply, known(2.0), None, None),
      (Multiply, known(2.0), known(-3.0), known(-6.0)),
      (Divide, known(0.0), None, known(0.0)),
      // Silence is no divisor that silences.
      (Divide, None, known(0.0), None),
      (Divide, known(3.0), known(4.0), known(0.75)),
      // The other one can be above it.
      (Max, known(0.0), None, None),
      (Max, known(0.0), known(2.0), known(2.0)),
      (Min, None, known(0.0), None),
      (Min, known(0.0), known(2.0), known(0.0)),
    ] {
    let (calculation, a, b, rest) = each
    @debug.assert_eq(calculation.rest(a, b), rest)
  }
}
