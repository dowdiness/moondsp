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
test "sine_of_q32's waveform error over a sweep is below -140 dBc" {
  @cqc.check(
    (c : Q32SweepCase) => {
      let mut error = 0.0
      let mut power = 0.0
      for i in 0U..<4096U {
        let u = c.offset + i * c.stride.0
        let reference = exact_sine(u)
        let out = @trig.sine_of_q32(u).to_double()
        error += (out - reference) * (out - reference)
        power += reference * reference
      }
      assert_true(10.0 * @math.log10(error / power) <= -140.0)
      true
    },
    count=25,
  )
}

///|
#derive(Debug)
priv struct OddSweepStride(UInt32)

///|
impl @cqc.Arbitrary for OddSweepStride with fn arbitrary(size, rs) {
  let raw : UInt32 = @cqc.Arbitrary::arbitrary(size, rs)
  OddSweepStride((raw | 1U) * 65537U)
}

///|
impl @cqc.Shrink for OddSweepStride with fn shrink(self) {
  if self.0 != 65537U {
    [OddSweepStride(65537U)].iter()
  } else {
    Iter::empty()
  }
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct Q32SweepCase {
  stride : OddSweepStride
  offset : UInt32
}
