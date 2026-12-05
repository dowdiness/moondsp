///|
test "low-pass filter smooths a step input" {
  let biquad = @dsp.Biquad()
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=8,
  )
  let buffer = @dsp.AudioBuffer::filled(8, init=1.0)

  biquad.update(
    @dsp.BiquadMode::LowPass,
    @dsp.CutoffFrequency(1000.0, context.sample_rate()),
    @dsp.QFactor(0.707),
  )

  biquad.process(context, buffer)

  assert_true(buffer.get(0) > 0.0)
  assert_true(buffer.get(0) < 1.0)
  assert_true(buffer.get(1) > buffer.get(0))
  assert_true(buffer.get(2) > buffer.get(1))
  assert_true(buffer.get(7) < 1.0)
}

///|
test "high-pass filter attenuates dc across successive blocks" {
  let biquad = @dsp.Biquad()
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=64,
  )
  let first = @dsp.AudioBuffer::filled(64, init=1.0)
  let second = @dsp.AudioBuffer::filled(64, init=1.0)

  biquad.update(
    @dsp.BiquadMode::HighPass,
    @dsp.CutoffFrequency(4000.0, context.sample_rate()),
    @dsp.QFactor(0.707),
  )

  biquad.process(context, first)
  biquad.process(context, second)

  assert_true(second.get(63).abs() < 0.001)
}

///|
test "band-pass filter rejects dc input" {
  let biquad = @dsp.Biquad()
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=64,
  )
  let first = @dsp.AudioBuffer::filled(64, init=1.0)
  let second = @dsp.AudioBuffer::filled(64, init=1.0)

  biquad.update(
    @dsp.BiquadMode::BandPass,
    @dsp.CutoffFrequency(4000.0, context.sample_rate()),
    @dsp.QFactor(0.707),
  )

  biquad.process(context, first)
  biquad.process(context, second)

  assert_true(second.get(63).abs() < 0.001)
}

///|
test "biquad respects context block size" {
  let biquad = @dsp.Biquad()
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=2,
  )
  let buffer = @dsp.AudioBuffer::filled(4, init=1.0)

  biquad.update(
    @dsp.BiquadMode::LowPass,
    @dsp.CutoffFrequency(1000.0, context.sample_rate()),
    @dsp.QFactor(0.707),
  )

  biquad.process(context, buffer)

  assert_true(buffer.get(0) > 0.0)
  assert_true(buffer.get(1) > buffer.get(0))
  @debug.assert_eq(buffer.get(2), 0.0)
  @debug.assert_eq(buffer.get(3), 0.0)
}

///|
test "biquad impulse preserves core trigonometric rounding across cutoff range" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=1,
  )
  let filter = @dsp.Biquad()
  let cutoffs = [ for i in 1..<4096 => i.to_double() * 24000.0 / 4096.0 ]
  // Both sides of reduction boundaries, including the near-Nyquist limit.
  for boundary in [6000.0, 12000.0, 18000.0, 23999.99999999999] {
    let bits = boundary.reinterpret_as_uint64()
    for offset in 0..<=8 {
      cutoffs.push((bits - offset.to_uint64()).reinterpret_as_double())
      let above = (bits + offset.to_uint64()).reinterpret_as_double()
      if above < 24000.0 {
        cutoffs.push(above)
      }
    }
  }
  for cutoff in cutoffs {
    let angle = 2.0 * @math.PI * (cutoff / 48000.0)
    let cosine = @math.cos(angle)
    let alpha = @math.sin(angle) / (2.0 * 0.73)
    let inverse = 1.0 / (1.0 + alpha)
    for mode in [@dsp.LowPass, @dsp.HighPass, @dsp.BandPass] {
      let numerator = match mode {
        LowPass => (1.0 - cosine) * 0.5
        HighPass => (1.0 + cosine) * 0.5
        BandPass => alpha
      }
      filter.reset()
      filter.update(
        mode,
        @dsp.CutoffFrequency(cutoff, context.sample_rate()),
        @dsp.QFactor(0.73),
      )
      assert_eq(filter.tick(1.0), numerator * inverse)
    }
  }
  // A cutoff below Nyquist is valid at any sample rate; dividing first keeps
  // 2π · cutoff from overflowing at a huge one.
  filter.update(
    @dsp.LowPass,
    @dsp.CutoffFrequency(4.0e307, @dsp.SampleRate(1.0e308)),
    @dsp.QFactor(0.73),
  )
  assert_true(@dsp.is_finite(filter.tick(1.0)))
}

///|
test "QFactor refuses a q whose reciprocal is not finite" {
  let refused = (q : Double) => {
    (Ok(@dsp.QFactor(q)) catch { e => Err(e) })
    is Err(@dsp.DspValueError::InvalidQFactor(got)) &&
    (got == q || (got.is_nan() && q.is_nan()))
  }
  assert_true(refused(5.0e-324))
  assert_true(refused(5.0e-309))
  assert_true(refused(0.0))
  assert_true(refused(0.0 / 0.0))
  assert_true(refused(1.0 / 0.0))
  assert_true(@dsp.is_q_factor(1.0e-308))
  assert_true(!@dsp.is_q_factor(5.0e-324))
  ignore(@dsp.QFactor(1.0e-308))
  ignore(@dsp.QFactor(1.7976931348623157e308))
}

///|
/// A filter of `case`'s mode, cutoff and Q, fed finite `before`, outputs a
/// non-finite sample for `case`'s non-finite input, then filters `after`
/// exactly as a fresh filter with the same coefficients does.
fn biquad_passes_non_finite(
  input : (UInt32, Array[Double], Array[Double]),
) -> Bool raise {
  let (case, raw_before, raw_after) = input
  let finite = (x : Double) => if x.abs() <= 1.0e6 { x } else { 0.5 }
  let rate = @dsp.SampleRate(48000.0)
  let modes = [@dsp.LowPass, @dsp.HighPass, @dsp.BandPass]
  let cutoffs = [20.0, 440.0, 1000.0, 5000.0, 12000.0, 23000.0]
  let qs = [0.3, 0.707, 2.0, 10.0]
  let poisons = [@double.not_a_number, @double.infinity, @double.neg_infinity]
  let case = case.reinterpret_as_int()
  let mode = modes[(case & 0xff) % 3]
  let cutoff = @dsp.CutoffFrequency(cutoffs[((case >> 8) & 0xff) % 6], rate)
  let q = @dsp.QFactor(qs[((case >> 16) & 0xff) % 4])
  let poison = poisons[((case >> 24) & 0x7f) % 3]
  let filter = @dsp.Biquad()
  filter.update(mode, cutoff, q)
  for x in raw_before {
    ignore(filter.tick(finite(x)))
  }
  guard !@dsp.is_finite(filter.tick(poison)) else { return false }
  let fresh = @dsp.Biquad()
  fresh.update(mode, cutoff, q)
  for x in raw_after {
    guard filter.tick(finite(x)) == fresh.tick(finite(x)) else { return false }
  }
  filter.tick(1.0) == fresh.tick(1.0)
}

///|
test "prop: a non-finite input comes out non-finite and the filter goes on from a cleared state" {
  @qc.quick_check_fn((input : (UInt32, Array[Double], Array[Double])) => {
    biquad_passes_non_finite(input) catch {
      _ => false
    }
  })
}

///|
test "a finite sample that overflows only the filter's state comes out non-finite and clears it" {
  let rate = @dsp.SampleRate(48000.0)
  let cutoff = @dsp.CutoffFrequency(20.0, rate)
  let q = @dsp.QFactor(0.707)
  let filter = @dsp.Biquad()
  filter.update(@dsp.HighPass, cutoff, q)
  assert_true(!@dsp.is_finite(filter.tick(1.0e308)))
  let fresh = @dsp.Biquad()
  fresh.update(@dsp.HighPass, cutoff, q)
  for x in [0.25, -0.5, 1.0] {
    assert_eq(filter.tick(x), fresh.tick(x))
  }
}
