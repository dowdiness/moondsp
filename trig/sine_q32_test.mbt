///|
fn exact_sine(units : UInt32) -> Double {
  @math.sin(2.0 * @math.PI * units.to_double() / 4294967296.0)
}

///|
/// Phases around every fold boundary, 255 units apart and one apart, and
/// a sweep of every 2¹⁶th phase.
fn sine_phases() -> Array[UInt32] {
  let units : Array[UInt32] = []
  for boundary in [0U, 1073741824U, 2147483648U, 3221225472U] {
    for k in 0U..<=256U {
      units.push(boundary + k * 255U)
      units.push(boundary - k * 255U)
      units.push(boundary + k)
      units.push(boundary - k)
    }
  }
  for i in 0U..<65536U {
    units.push(i << 16)
  }
  units
}

///|
test "sine_of_q32 stays within 2.1e-7 of sin and within [-1, 1] across every fold boundary and a sweep" {
  for u in sine_phases() {
    let out = @trig.sine_of_q32(u)
    assert_true((out.to_double() - exact_sine(u)).abs() <= 2.1e-7)
    assert_true(out >= -1.0 && out <= 1.0)
  }
}

///|
test "sine_of_q32 is 0 at the zero crossings and odd about them" {
  assert_eq(@trig.sine_of_q32(0), 0.0)
  assert_eq(@trig.sine_of_q32(2147483648), 0.0)
  for u in sine_phases() {
    assert_eq(@trig.sine_of_q32(0U - u), -@trig.sine_of_q32(u))
  }
}

///|
test "sine_of_q32's waveform error over a sweep is below -100 dBc" {
  let mut error = 0.0
  let mut power = 0.0
  for i in 0U..<65536U {
    // An odd stride, so the sweep visits phases off the power-of-two grid.
    let u = i * 65537U * 40503U
    let reference = exact_sine(u)
    let out = @trig.sine_of_q32(u).to_double()
    error += (out - reference) * (out - reference)
    power += reference * reference
  }
  assert_true(10.0 * @math.log10(error / power) <= -100.0)
}

///|
test "sine_quarter of NaN is NaN" {
  assert_true(@trig.sine_quarter(0.0 / 0.0).is_nan())
}
