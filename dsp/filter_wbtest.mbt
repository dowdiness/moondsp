///|
test "low-pass coefficients are normalized and symmetric" {
  let biquad = Biquad()
  let context = DspContext(sample_rate=SampleRate(48000.0), block_size=128)

  biquad.configure(
    BiquadMode::LowPass,
    CutoffFrequency::hz(1000.0, context.sample_rate()),
    QFactor(0.707),
  )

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

  biquad.configure(
    BiquadMode::HighPass,
    CutoffFrequency::hz(1000.0, context.sample_rate()),
    QFactor(0.707),
  )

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

  biquad.configure(
    BiquadMode::BandPass,
    CutoffFrequency::hz(1000.0, context.sample_rate()),
    QFactor(0.707),
  )

  assert_approx_eq(biquad.b1, 0.0, 0.000000000001)
  assert_approx_eq(biquad.b0, -biquad.b2, 0.000000000001)
  assert_true(biquad.b0 > 0.0)
  assert_true(biquad.a1 < 0.0)
  assert_true(biquad.a2 > 0.0)
}

///|
/// A double from all of `bits`' patterns, or one of `edges`, by `pick`.
fn biquad_case_value(
  bits : UInt64,
  pick : UInt64,
  edges : FixedArray[Double],
) -> Double {
  let index = (pick % (edges.length() + 1).to_uint64()).to_int()
  if index == edges.length() {
    bits.reinterpret_as_double().abs()
  } else {
    edges[index]
  }
}

///|
/// Every mode's coefficients are finite for every sample rate, cutoff and Q
/// their types accept.
fn coefficients_are_finite(bits : Array[UInt64]) -> Bool {
  let at = (index : Int32) => {
    if index < bits.length() {
      bits[index]
    } else {
      (index + 1).to_uint64() * 0x9E3779B97F4A7C15UL
    }
  }
  let pick = at(3)
  let hz = biquad_case_value(at(0), pick, [48000.0, 1.0, 1.0e308])
  let rate = SampleRate(hz) catch { _ => return true }
  let cutoff_hz = biquad_case_value(at(1), pick >> 4, [
    hz * 0.4999999999999999,
    5.0e-324,
    hz * 0.25,
  ])
  let cutoff = CutoffFrequency::hz(cutoff_hz, rate) catch { _ => return true }
  let q_value = biquad_case_value(at(2), pick >> 8, [
    5.0e-324, 5.562684646268003e-309, 5.562684646268004e-309, 1.0e-308, 2.2250738585072014e-308,
    1.7976931348623157e308,
  ])
  let q = QFactor(q_value) catch { _ => return true }
  for mode in [LowPass, HighPass, BandPass] {
    let biquad = Biquad()
    biquad.configure(mode, cutoff, q)
    guard is_finite(biquad.b0) &&
      is_finite(biquad.b1) &&
      is_finite(biquad.b2) &&
      is_finite(biquad.a1) &&
      is_finite(biquad.a2) else {
      return false
    }
  }
  true
}

///|
test "prop: every accepted sample rate, cutoff and Q gives finite coefficients" {
  @qc.quick_check_fn(coefficients_are_finite, max_success=5000)
}

///|
fn assert_approx_eq(
  actual : Double,
  expected : Double,
  epsilon : Double,
) -> Unit raise {
  assert_true((actual - expected).abs() <= epsilon)
}
