///|
/// What a shaper that was given `from` gives for `to`.
fn between(
  curve : @dsp.Curve,
  from : Float,
  to : Float,
  amount : Float,
) -> Double {
  let shaper = @dsp.Waveshaper(curve)
  ignore(shaper.tick(from, amount~))
  shaper.tick(to, amount~).to_double()
}

///|
fn is_near(
  value : Double,
  expected : Double,
  within~ : Double = 1.0e-6,
) -> Unit raise {
  if !((value - expected).abs() <= within) {
    fail("\{value} is not \{expected}")
  }
}

///|
/// With the amount sqrt(3), 1 + a² is 4.
let root_3 : Float = 1.7320508

///|
test "a level that stands is read from the curve" {
  let warm = x => between(Warm, x, x, root_3)
  is_near(warm(1.0), 1.0)
  is_near(warm(-1.0), -1.0)
  // 2 / sqrt(3) / sqrt(1 + 1)
  is_near(warm(0.57735027), 0.8164966)
  // 2 * 4 / sqrt(1 + 48)
  is_near(warm(4.0), 8.0 / 7.0)
  let fold = (x, amount) => between(Fold, x, x, amount)
  is_near(fold(1.0, 1.0), 1.0)
  is_near(fold(0.5, 2.0), 1.0)
  is_near(fold(1.0, 2.0), 0.0)
  is_near(fold(1.0, 3.0), -1.0)
  is_near(fold(-1.0, 3.0), 1.0)
  // Below 1, full scale stays there too.
  is_near(fold(1.0, 0.5), 1.0)
  // sin(π/8) / sin(π/4)
  is_near(fold(0.5, 0.5), 0.5411961)
}

///|
test "between two samples the curve is averaged" {
  // 2 (sqrt(1 + 3) - 1) / 3
  is_near(between(Warm, 0.0, 1.0, root_3), 2.0 / 3.0)
  is_near(between(Warm, 1.0, 0.0, root_3), 2.0 / 3.0)
  is_near(between(Warm, -1.0, 1.0, root_3), 0.0)
  // The mean of sin(πx) from 0 to 1.
  is_near(between(Fold, 0.0, 1.0, 2.0), 0.6366198)
  // (4/π) (sqrt(2) - 1)
  is_near(between(Fold, 0.0, 1.0, 0.5), 0.5273931)
}

///|
test "an amount of 0, less, or none is the middle of two samples" {
  for curve in [@dsp.Curve::Warm, Fold] {
    for
      amount in [(0.0 : Float), -3.0, @float.not_a_number, @float.neg_infinity] {
      is_near(between(curve, 0.2, 0.6, amount), 0.4)
    }
    assert_eq(
      between(curve, 0.2, 0.6, @float.infinity),
      between(curve, 0.2, 0.6, 100.0),
    )
  }
}

///|
/// The curve at `x`, as it is meant.
fn exact(curve : @dsp.Curve, x : Double, a : Double) -> Double {
  match curve {
    Warm => x * ((1.0 + a * a) / (1.0 + a * a * x * x)).sqrt()
    Fold => {
      let quarter = @math.PI / 2.0
      let top = if a < 1.0 { @math.sin(quarter * a) } else { 1.0 }
      @math.sin(quarter * a * x) / top
    }
    Crush => {
      let steps = @math.pow(2.0, a - 1.0)
      (x * steps).round() / steps
    }
  }
}

///|
/// Simpson's rule in `Double`, over steps far smaller than a fold.
fn exact_mean(
  curve : @dsp.Curve,
  from : Double,
  to : Double,
  a : Double,
) -> Double {
  let steps = 400
  let mut sum = exact(curve, from, a) + exact(curve, to, a)
  for i in 1..<steps {
    let x = from + (to - from) * i.to_double() / steps.to_double()
    sum += exact(curve, x, a) * (if i % 2 == 1 { 4.0 } else { 2.0 })
  }
  sum / (3.0 * steps.to_double())
}

///|
/// Steps of every size, down to those where a difference would lose all its digits.
test "the average is that of the curve, for any step" {
  for curve in [@dsp.Curve::Warm, Fold] {
    for amount in [0.001, 0.3, 0.999, 1.0, 1.7, 4.0, 12.0] {
      for from in [-1.5, -0.7, -0.001, 0.0, 0.31, 1.0] {
        for step in [0.0, 1.0e-7, 1.0e-4, 0.01, 0.4, 1.1] {
          let to = from + step
          is_near(
            between(
              curve,
              Float::from_double(from),
              Float::from_double(to),
              Float::from_double(amount),
            ),
            exact_mean(curve, from, to, amount),
            within=3.0e-6,
          )
        }
      }
    }
  }
}

///|
/// A few numbers of any size, also none at all.
fn any_samples() -> Array[Float] {
  let noise = @dsp.Noise(7)
  let samples = [
    (0.0 : Float),
    @float.not_a_number,
    @float.infinity,
    @float.neg_infinity,
    @float.max_value,
    -@float.max_value,
    1.0e-30,
  ]
  for i in 0..<3000 {
    let size : Float = match i % 5 {
      0 => 1.0e-4
      1 => 1.0
      2 => 3.0
      3 => 1000.0
      _ => 1.0e9
    }
    samples.push(noise.tick() * size)
  }
  samples
}

///|
test "it gives a number whatever it is given, and no louder than it says" {
  let samples = any_samples()
  for curve in [@dsp.Curve::Warm, Fold, Crush] {
    for
      amount in [
        (0.0 : Float),
        1.0e-20,
        0.01,
        0.6,
        1.0,
        2.5,
        40.0,
        1.0e30,
        @float.not_a_number,
      ] {
      let shaper = @dsp.Waveshaper(curve)
      let mut last = 0.0
      for sample in samples {
        let given = if sample.is_nan() { 0.0 } else { sample.abs().to_double() }
        let most = curve.range(
            @dsp.Range::only(given.max(last)),
            amount=@dsp.Range::only(amount.to_double()),
          ).most
        let out = shaper.tick(sample, amount~).to_double()
        guard out.abs() <= most * 1.00001 + 1.0e-12 else {
          fail("\{amount}: \{last}, \{sample} give \{out}, more than \{most}")
        }
        last = given
      }
    }
  }
}

///|
/// In a loop it matters how far two sounds get from each other, not how loud one is.
test "two sounds get apart by no more than the largest gain" {
  let samples = any_samples().filter(x => x.abs() <= 3.0)
  for curve in [@dsp.Curve::Warm, Fold] {
    for amount in [(0.3 : Float), 0.99, 1.0, 2.0, 9.0] {
      let gain = curve.most_gain(amount.to_double())
      for i in 0..<(samples.length() - 3) {
        let (u, v) = (samples[i], samples[i + 1])
        let (u2, v2) = (u + samples[i + 2] * 0.01, v + samples[i + 3] * 0.01)
        let apart = (u2 - u).abs().max((v2 - v).abs()).to_double()
        let out = (between(curve, u2, v2, amount) - between(curve, u, v, amount)).abs()
        guard out <= gain * apart + 3.0e-6 else {
          fail("\{amount}: \{out} from \{apart}, more than \{gain} times")
        }
      }
    }
  }
  // Reached by what is quiet.
  is_near(between(Warm, 1.0e-4, 1.0e-4, root_3) / 1.0e-4, 2.0, within=1.0e-4)
  is_near(@dsp.Curve::Warm.most_gain(3.0.sqrt()), 2.0, within=1.0e-4)
  is_near(@dsp.Curve::Fold.most_gain(2.0), @math.PI, within=1.0e-4)
}

///|
test "after a reset it is as new" {
  let shaper = @dsp.Waveshaper(Fold)
  ignore(shaper.tick(0.9, amount=2.0))
  shaper.reset()
  assert_eq(
    shaper.tick(0.4, amount=2.0),
    @dsp.Waveshaper(Fold).tick(0.4, amount=2.0),
  )
}

///|
test "steps are rounded to, and averaged between two samples" {
  let crush = (from, to, bits) => between(Crush, from, to, bits)
  // 3 bits are 4 steps: 0.3 is 1.2 of them, and 0.4 is 1.6.
  is_near(crush(0.3, 0.3, 3.0), 0.25)
  is_near(crush(-0.4, -0.4, 3.0), -0.5)
  is_near(crush(0.12, -0.12, 3.0), 0.0)
  // From 0 to 1 step, half the way is at 0.
  is_near(crush(0.0, 0.25, 3.0), 0.125)
  // From 1.2 to 1.6 steps, a quarter of the way is at 2.
  is_near(crush(0.3, 0.4, 3.0), 0.3125)
  // Louder than full scale goes on in the same steps.
  is_near(crush(1.3, 1.3, 3.0), 1.25)
  // 1.5 bits are sqrt(2) steps.
  is_near(crush(0.6, 0.6, 1.5), 0.70710677)
  // The fewest and the most.
  for bits in [(1.0 : Float), 0.0, -7.0, @float.neg_infinity] {
    is_near(crush(0.6, 0.6, bits), 1.0)
    is_near(crush(0.4, 0.4, bits), 0.0)
  }
  for bits in [(24.0 : Float), 90.0, @float.infinity, @float.not_a_number] {
    is_near(crush(0.31, 0.37, bits), 0.34)
  }
}

///|
/// Read at many points, which misses each edge by less than one of them.
test "the average of steps is that of the curve, for any way" {
  let points = 2000
  for bits in [1.0, 2.6, 4.0, 7.0] {
    for from in [-1.2, -0.3, 0.0, 0.0624, 0.9] {
      for way in [1.0e-6, 0.002, 0.1, 0.8, 1.9] {
        let mut sum = 0.0
        for i in 0..<points {
          let x = from + way * (i.to_double() + 0.5) / points.to_double()
          sum += exact(Crush, x, bits)
        }
        let got = between(
          Crush,
          Float::from_double(from),
          Float::from_double(from + way),
          Float::from_double(bits),
        )
        is_near(got, sum / points.to_double(), within=0.002)
      }
    }
  }
}

///|
test "what leaves a wave as it is" {
  let bends_nothing = (curve : @dsp.Curve, amounts : Array[Double]) => {
    amounts.map(amount => curve.bends_nothing(amount))
  }
  assert_eq(bends_nothing(Warm, [-1.0, 0.0, 0.01]), [true, true, false])
  assert_eq(bends_nothing(Fold, [-1.0, 0.0, 0.01]), [true, true, false])
  assert_eq(bends_nothing(Crush, [0.0, 23.9, 24.0]), [false, false, true])
}

///|
/// Each `Float` around the edges, where the way over an edge is as short as it can be.
test "an average of steps lies between the steps of both ends" {
  for
    bits, edges in {
      1: [(0.5 : Float), 1.5],
      4: [0.0625, 0.4375, 0.9375],
      12: [0.000244140625, 0.500244140625],
    } {
    for edge in edges {
      let near = [
        for i in -6..<7 => {
          Float::reinterpret_from_int(edge.reinterpret_as_int() + i)
        }
      ]
      for from in near {
        for to in near {
          for sign in [(1.0 : Float), -1.0] {
            let got = between(
              Crush,
              from * sign,
              to * sign,
              Float::from_int(bits),
            )
            let a = exact(Crush, from.to_double(), bits.to_double())
            let b = exact(Crush, to.to_double(), bits.to_double())
            let got = got * sign.to_double()
            guard got >= a.min(b) - 1.0e-6 && got <= a.max(b) + 1.0e-6 else {
              fail("\{bits} bits: \{from} to \{to} gives \{got}")
            }
          }
        }
      }
    }
  }
}
