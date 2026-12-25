///|
test "prewarp_cutoff_gain matches math::tan across audible cutoffs" {
  let sample_rate = 48000.0
  let cutoffs_hz : Array[Double] = [
    20.0, 50.0, 100.0, 250.0, 440.0, 1000.0, 2500.0, 5000.0, 8000.0, 10000.0, 12000.0,
    15000.0, 18000.0, 20000.0, 22000.0, 23500.0,
  ]
  for hz in cutoffs_hz {
    let turns = hz / sample_rate
    let approx = prewarp_cutoff_gain(Float::from_double(turns)).to_double()
    let exact = @math.tan(@math.PI * turns)
    let rel_err = (approx - exact).abs() / exact
    assert_true(rel_err < 1.0e-5)
  }
}

///|
/// A double from all of `bits`' patterns, or one of `edges`, by `pick`.
fn filter_case_value(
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
fn svf_coefficients_are_finite(bits : Array[UInt64]) -> Bool {
  let at = (index : Int32) => {
    if index < bits.length() {
      bits[index]
    } else {
      (index + 1).to_uint64() * 0x9E3779B97F4A7C15UL
    }
  }
  let pick = at(3)
  let hz = filter_case_value(at(0), pick, [48000.0, 1.0, 1.0e308])
  let rate = SampleRate(hz) catch { _ => return true }
  let cutoff_hz = filter_case_value(at(1), pick >> 4, [
    hz * 0.49,
    5.0e-324,
    hz * 0.25,
  ])
  let cutoff = CutoffFrequency::hz(cutoff_hz, rate) catch { _ => return true }
  let q_value = filter_case_value(at(2), pick >> 8, [
    5.0e-324, 0.0001, 0.001, 0.707, 10.0, 1.7976931348623157e308,
  ])
  let q = QFactor(q_value) catch { _ => return true }
  let svf = Svf(q~)
  svf.set_cutoff(cutoff)
  svf.warp.is_finite() &&
  svf.damping.is_finite() &&
  svf.a1.is_finite() &&
  svf.a1 > 0.0 &&
  svf.a2.is_finite() &&
  svf.a3.is_finite()
}

///|
test "prop: every accepted sample rate, cutoff, and Q gives finite Svf coefficients" {
  @qc.quick_check_fn(svf_coefficients_are_finite, max_success=5000)
}

///|
test "a filter left in silence comes to exact zeros, not denormals" {
  let cutoff = CutoffFrequency::nearest_hz(4800.0, SampleRate(48000.0))
  let svf = Svf(q=QFactor(0.707))
  ignore(svf.tick(1.0, cutoff~))
  for _ in 0..<2000 {
    ignore(svf.tick(0.0, cutoff~))
    for state in [svf.band_state, svf.low_state] {
      assert_true(state == 0.0 || state.abs() >= DENORMAL_FLUSH_THRESHOLD)
    }
  }
  assert_eq(svf.band_state, 0.0)
  assert_eq(svf.low_state, 0.0)
}
