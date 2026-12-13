///|
test "low-pass filter smooths a step input" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=8,
  )
  let buffer = @dsp.AudioBuffer::filled(8, init=1.0)
  let biquad = @dsp.Biquad(
    mode=@dsp.BiquadMode::LowPass,
    cutoff=@dsp.CutoffFrequency::hz(1000.0, context.sample_rate()),
    q=@dsp.QFactor(0.707),
  )

  biquad.process_in_place(buffer.mut_view())

  assert_true(buffer.get(0) > 0.0)
  assert_true(buffer.get(0) < 1.0)
  assert_true(buffer.get(1) > buffer.get(0))
  assert_true(buffer.get(2) > buffer.get(1))
  assert_true(buffer.get(7) < 1.0)
}

///|
test "high-pass filter attenuates dc across successive blocks" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=64,
  )
  let first = @dsp.AudioBuffer::filled(64, init=1.0)
  let second = @dsp.AudioBuffer::filled(64, init=1.0)
  let biquad = @dsp.Biquad(
    mode=@dsp.BiquadMode::HighPass,
    cutoff=@dsp.CutoffFrequency::hz(4000.0, context.sample_rate()),
    q=@dsp.QFactor(0.707),
  )

  biquad.process_in_place(first.mut_view())
  biquad.process_in_place(second.mut_view())

  assert_true(second.get(63).abs() < 0.001)
}

///|
test "band-pass filter rejects dc input" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=64,
  )
  let first = @dsp.AudioBuffer::filled(64, init=1.0)
  let second = @dsp.AudioBuffer::filled(64, init=1.0)
  let biquad = @dsp.Biquad(
    mode=@dsp.BiquadMode::BandPass,
    cutoff=@dsp.CutoffFrequency::hz(4000.0, context.sample_rate()),
    q=@dsp.QFactor(0.707),
  )

  biquad.process_in_place(first.mut_view())
  biquad.process_in_place(second.mut_view())

  assert_true(second.get(63).abs() < 0.001)
}

///|
test "biquad respects slice length and leaves tail untouched" {
  let rate = @dsp.SampleRate(48000.0)
  let buffer = @dsp.AudioBuffer::filled(4, init=1.0)
  let biquad = @dsp.Biquad(
    mode=@dsp.BiquadMode::LowPass,
    cutoff=@dsp.CutoffFrequency::hz(1000.0, rate),
    q=@dsp.QFactor(0.707),
  )

  biquad.process_in_place(buffer.mut_view(end=2))

  assert_true(buffer.get(0) > 0.0)
  assert_true(buffer.get(1) > buffer.get(0))
  @debug.assert_eq(buffer.get(2), 1.0)
  @debug.assert_eq(buffer.get(3), 1.0)
}

///|
test "biquad impulse preserves core trigonometric rounding across cutoff range" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=1,
  )
  let filter = @dsp.Biquad(
    mode=@dsp.LowPass,
    cutoff=@dsp.CutoffFrequency::hz(1000.0, context.sample_rate()),
    q=@dsp.QFactor(0.73),
  )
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
      filter.configure(
        mode~,
        cutoff=@dsp.CutoffFrequency::hz(cutoff, context.sample_rate()),
        q=@dsp.QFactor(0.73),
      )
      assert_eq(filter.tick(1.0), Float::from_double(numerator * inverse))
    }
  }
  // A cutoff below Nyquist is valid at any sample rate; dividing first keeps
  // 2π · cutoff from overflowing at a huge one.
  filter.configure(
    mode=@dsp.LowPass,
    cutoff=@dsp.CutoffFrequency::hz(4.0e307, @dsp.SampleRate(1.0e308)),
    q=@dsp.QFactor(0.73),
  )
  assert_true(@dsp.is_finite(filter.tick(1.0).to_double()))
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
  assert_true(@dsp.QFactor::is_valid(1.0e-308))
  assert_true(!@dsp.QFactor::is_valid(5.0e-324))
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
  let finite = (x : Double) => {
    Float::from_double(if x.abs() <= 1.0e6 { x } else { 0.5 })
  }
  let rate = @dsp.SampleRate(48000.0)
  let modes = [@dsp.LowPass, @dsp.HighPass, @dsp.BandPass]
  let cutoffs = [20.0, 440.0, 1000.0, 5000.0, 12000.0, 23000.0]
  let qs = [0.3, 0.707, 2.0, 10.0]
  let poisons = [@double.not_a_number, @double.infinity, @double.neg_infinity]
  let case = case.reinterpret_as_int()
  let mode = modes[(case & 0xff) % 3]
  let cutoff = @dsp.CutoffFrequency::hz(cutoffs[((case >> 8) & 0xff) % 6], rate)
  let q = @dsp.QFactor(qs[((case >> 16) & 0xff) % 4])
  let poison = poisons[((case >> 24) & 0x7f) % 3]
  let filter = @dsp.Biquad(mode~, cutoff~, q~)
  for x in raw_before {
    ignore(filter.tick(finite(x)))
  }
  guard !@dsp.is_finite(filter.tick(Float::from_double(poison)).to_double()) else {
    return false
  }
  let fresh = @dsp.Biquad(mode~, cutoff~, q~)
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
test "prop: finite samples that overflow binary32 return signed infinity and clear the filter" {
  @qc.quick_check_fn_error(fn(seed : UInt32) raise {
    let cutoff = @dsp.CutoffFrequency::hz(12000.0, @dsp.SampleRate(48000.0))
    let q = @dsp.QFactor(10.0)
    let filter = @dsp.Biquad(mode=@dsp.LowPass, cutoff~, q~)
    let fresh = @dsp.Biquad(mode=@dsp.LowPass, cutoff~, q~)
    let sign = if seed % 2 == 0 { 1.0 } else { -1.0 }
    let x = Float::from_double(
      sign * (3.0e38 + (seed % 3000).to_double() * 1.0e34),
    )
    assert_true(@dsp.is_finite(filter.tick(x).to_double()))
    assert_eq(filter.tick(x).to_double(), sign * @double.infinity)
    let probe : Array[Float] = [0.25, -0.5, 1.0]
    for sample in probe {
      assert_eq(filter.tick(sample), fresh.tick(sample))
    }
  })
}

///|
test "prop: biquad block partitions match scalar samples and continuation" {
  @qc.quick_check_fn_error(fn(seed : UInt32) raise {
    let rate = @dsp.SampleRate(48000.0)
    let mode = [@dsp.LowPass, @dsp.HighPass, @dsp.BandPass][(seed % 3).reinterpret_as_int()]
    let cutoff = @dsp.CutoffFrequency::hz(
      440.0 + (seed % 7000).to_double(),
      rate,
    )
    let q = @dsp.QFactor(2.0)
    let scalar = @dsp.Biquad(mode~, cutoff~, q~)
    let blocked = @dsp.Biquad(mode~, cutoff~, q~)
    let split = 1 + (seed / 3 % 31).reinterpret_as_int()
    let mut phase = seed
    for count in [split, 32 - split] {
      let buffer = @dsp.AudioBuffer::filled(count)
      let expected = FixedArray::makei(count, i => {
        phase = phase * 1664525U + 1013904223U
        let sample = Float::from_double(
          phase.reinterpret_as_int().to_double() / 2147483648.0,
        )
        buffer.set(i, sample)
        scalar.tick(sample)
      })
      blocked.process_in_place(buffer.mut_view(end=count))
      for i in 0..<count {
        assert_eq(buffer.get(i), expected[i])
      }
    }
    for _ in 0..<2 {
      assert_eq(blocked.tick(0.0), scalar.tick(0.0))
    }
  })
}

///|
test "prop: low-cutoff high-Q impulse follows the conjugate pole response" {
  @qc.quick_check_fn_error(
    fn(seed : UInt32) raise {
      let hz = 1.0 + (seed % 4).to_double()
      let q = 10.0 + (seed / 4 % 23).to_double()
      let w = 2.0 * @math.PI * hz / 48000.0
      let alpha = @math.sin(w) / (2.0 * q)
      let radius = ((1.0 - alpha) / (1.0 + alpha)).sqrt()
      let theta = @math.atan2(
        @math.sin(w) * (1.0 - 0.25 / (q * q)).sqrt(),
        @math.cos(w),
      )
      let g = (n : Int32) => {
        @math.pow(radius, n.to_double()) *
        @math.sin((n + 1).to_double() * theta) /
        @math.sin(theta)
      }
      let b0 = @math.pow(@math.sin(w / 2.0), 2.0) / (1.0 + alpha)
      let n = 3000 + (seed / 92 % 12001).reinterpret_as_int()
      let expected = b0 * (g(n) + 2.0 * g(n - 1) + g(n - 2))
      let f = @dsp.Biquad(
        mode=@dsp.LowPass,
        cutoff=@dsp.CutoffFrequency::hz(hz, @dsp.SampleRate(48000.0)),
        q=@dsp.QFactor(q),
      )
      ignore(f.tick(1.0))
      for _ in 1..<n {
        ignore(f.tick(0.0))
      }
      assert_true((f.tick(0.0).to_double() - expected).abs() <= w * 2.0e-7)
    },
    max_success=40,
  )
}

///|
test "Biquad::set_mode, set_cutoff, and set_q match configure and preserve delay state" {
  let rate = @dsp.SampleRate(48000.0)
  let c1 = @dsp.CutoffFrequency::hz(1000.0, rate)
  let c2 = @dsp.CutoffFrequency::hz(2400.0, rate)
  let q1 = @dsp.QFactor(0.707)
  let q2 = @dsp.QFactor(2.5)

  let via_setters = @dsp.Biquad(mode=@dsp.LowPass, cutoff=c1, q=q1)
  let via_configure = @dsp.Biquad(mode=@dsp.LowPass, cutoff=c1, q=q1)

  // Warm up delay state identically on both filters.
  for x in ([0.5, -0.25, 0.75, -0.1] : Array[Float]) {
    assert_eq(via_setters.tick(x), via_configure.tick(x))
  }

  // Update each parameter independently vs together.
  via_setters.set_cutoff(c2)
  via_configure.configure(mode=@dsp.LowPass, cutoff=c2, q=q1)
  assert_eq(via_setters.tick(0.4), via_configure.tick(0.4))

  via_setters.set_q(q2)
  via_configure.configure(mode=@dsp.LowPass, cutoff=c2, q=q2)
  assert_eq(via_setters.tick(-0.3), via_configure.tick(-0.3))

  via_setters.set_mode(@dsp.BandPass)
  via_configure.configure(mode=@dsp.BandPass, cutoff=c2, q=q2)
  for x in ([0.2, 0.8, -0.6, 0.0] : Array[Float]) {
    assert_eq(via_setters.tick(x), via_configure.tick(x))
  }
}
