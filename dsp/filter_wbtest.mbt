///|
test "low-pass coefficients are normalized and symmetric" {
  let biquad = Biquad()
  let context = DspContext(sample_rate=SampleRate(48000.0), block_size=128)

  biquad.update(
    BiquadMode::LowPass,
    CutoffFrequency(1000.0, context.sample_rate()),
    QFactor(0.707),
  )

  assert_true(biquad.configured)
  assert_approx_eq(biquad.b0, biquad.b2, 0.000000000001)
  assert_true(biquad.b0 > 0.0)
  assert_true(biquad.b1 > biquad.b0)
  assert_true(biquad.a1 < 0.0)
  assert_true(biquad.a2 > 0.0)
}

///|
test "high-pass coefficients are normalized and symmetric" {
  let biquad = Biquad()
  let context = DspContext(sample_rate=SampleRate(48000.0), block_size=128)

  biquad.update(
    BiquadMode::HighPass,
    CutoffFrequency(1000.0, context.sample_rate()),
    QFactor(0.707),
  )

  assert_true(biquad.configured)
  assert_approx_eq(biquad.b0, biquad.b2, 0.000000000001)
  assert_true(biquad.b0 > 0.0)
  assert_true(biquad.b1 < 0.0)
  assert_true(biquad.a1 < 0.0)
  assert_true(biquad.a2 > 0.0)
}

///|
test "band-pass coefficients keep zero center tap" {
  let biquad = Biquad()
  let context = DspContext(sample_rate=SampleRate(48000.0), block_size=128)

  biquad.update(
    BiquadMode::BandPass,
    CutoffFrequency(1000.0, context.sample_rate()),
    QFactor(0.707),
  )

  assert_true(biquad.configured)
  assert_approx_eq(biquad.b1, 0.0, 0.000000000001)
  assert_approx_eq(biquad.b0, -biquad.b2, 0.000000000001)
  assert_true(biquad.b0 > 0.0)
  assert_true(biquad.a1 < 0.0)
  assert_true(biquad.a2 > 0.0)
}

///|
test "an update whose coefficients overflow clears coefficients and delay state" {
  let biquad = Biquad()
  let context = DspContext(sample_rate=SampleRate(48000.0), block_size=128)

  biquad.update(
    BiquadMode::LowPass,
    CutoffFrequency(1000.0, context.sample_rate()),
    QFactor(0.707),
  )
  ignore(biquad.tick(1.0))

  assert_true(biquad.z1 != 0.0 || biquad.z2 != 0.0)
  biquad.update(
    BiquadMode::LowPass,
    CutoffFrequency(1000.0, context.sample_rate()),
    QFactor(5.0e-324),
  )

  assert_eq(biquad.configured, false)
  assert_eq(biquad.b0, 0.0)
  assert_eq(biquad.b1, 0.0)
  assert_eq(biquad.b2, 0.0)
  assert_eq(biquad.a1, 0.0)
  assert_eq(biquad.a2, 0.0)
  assert_eq(biquad.z1, 0.0)
  assert_eq(biquad.z2, 0.0)
}

///|
fn assert_approx_eq(
  actual : Double,
  expected : Double,
  epsilon : Double,
) -> Unit raise {
  assert_true((actual - expected).abs() <= epsilon)
}
