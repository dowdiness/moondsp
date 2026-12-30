///|
test "PulseWidth validates bounds and rejects out-of-range or non-finite values" {
  assert_eq(@dsp.PulseWidth::min(), 0.01)
  assert_eq(@dsp.PulseWidth::max(), 0.99)
  assert_eq(@dsp.PulseWidth::center().value(), 0.5)
  assert_eq(@dsp.PulseWidth(0.5).value(), 0.5)
  // A width is truncated to whole units of 2⁻³² turn, but kept at least
  // 0.01: 0.01 · 2³² = 42949672.96 is held as 42949673 units.
  assert_eq(@dsp.PulseWidth(0.01).value(), 42949673.0 * 0x1.0p-32)
  for width in [0.3, 0.99] {
    let value = @dsp.PulseWidth(width).value()
    assert_true(value <= width && value > width - 0x1.0p-32)
  }
  for
    bad in [
      0.0, 0.0099, 0.9901, 1.0, -0.5, 2.0, @double.not_a_number, @double.infinity,
      @double.neg_infinity,
    ] {
    let res : Result[@dsp.PulseWidth, Error] = Ok(@dsp.PulseWidth(bad)) catch {
      e => Err(e)
    }
    assert_true(res is Err(@dsp.DspValueError::InvalidPulseWidth(_)))
  }
}

///|
test "PulseWidth::clamped handles edge inputs" {
  let lowest = @dsp.PulseWidth(@dsp.PulseWidth::min())
  let highest = @dsp.PulseWidth(@dsp.PulseWidth::max())
  assert_eq(@dsp.PulseWidth(0.25).value(), 0.25)
  assert_eq(@dsp.PulseWidth::clamped(0.5).value(), 0.5)
  assert_eq(@dsp.PulseWidth::clamped(0.0), lowest)
  assert_eq(@dsp.PulseWidth::clamped(-5.0), lowest)
  assert_eq(@dsp.PulseWidth::clamped(@double.neg_infinity), lowest)
  assert_eq(@dsp.PulseWidth::clamped(1.0), highest)
  assert_eq(@dsp.PulseWidth::clamped(5.0), highest)
  assert_eq(@dsp.PulseWidth::clamped(@double.infinity), highest)
  assert_eq(@dsp.PulseWidth::clamped(@double.not_a_number).value(), 0.5)
}

///|
test "prop: a pulse width's value makes the same width, in [0.01, 0.99]" {
  @qc.quick_check_fn((bits : UInt64) => {
    try {
      let width = match bits % 4UL {
        0UL => @dsp.PulseWidth::min()
        1UL => @dsp.PulseWidth::max()
        _ => 0.01 + (bits >> 2).to_double() * 0x1.0p-64 * 0.98
      }
      let pw = @dsp.PulseWidth(width)
      @dsp.PulseWidth(pw.value()) == pw
    } catch {
      _ => false
    }
  })
}
