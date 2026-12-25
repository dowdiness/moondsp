///|
test "low-pass filter smooths a step input" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=8,
  )
  let buffer = @dsp.AudioBuffer::filled(8, init=1.0)
  let cutoff = @dsp.CutoffFrequency::hz(1000.0, context.sample_rate())
  let filter = @dsp.Svf(q=@dsp.QFactor(0.707))

  filter.process_in_place(buffer.mut_view(), cutoff~, mode=@dsp.LowPass)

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
  let cutoff = @dsp.CutoffFrequency::hz(4000.0, context.sample_rate())
  let filter = @dsp.Svf(q=@dsp.QFactor(0.707))

  filter.process_in_place(first.mut_view(), cutoff~, mode=@dsp.HighPass)
  filter.process_in_place(second.mut_view(), cutoff~, mode=@dsp.HighPass)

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
  let cutoff = @dsp.CutoffFrequency::hz(4000.0, context.sample_rate())
  let filter = @dsp.Svf(q=@dsp.QFactor(0.707))

  filter.process_in_place(first.mut_view(), cutoff~, mode=@dsp.BandPass)
  filter.process_in_place(second.mut_view(), cutoff~, mode=@dsp.BandPass)

  assert_true(second.get(63).abs() < 0.001)
}

///|
test "a filter respects slice length and leaves tail untouched" {
  let rate = @dsp.SampleRate(48000.0)
  let buffer = @dsp.AudioBuffer::filled(4, init=1.0)
  let cutoff = @dsp.CutoffFrequency::hz(1000.0, rate)
  let filter = @dsp.Svf(q=@dsp.QFactor(0.707))

  filter.process_in_place(buffer.mut_view(end=2), cutoff~, mode=@dsp.LowPass)

  assert_true(buffer.get(0) > 0.0)
  assert_true(buffer.get(1) > buffer.get(0))
  @debug.assert_eq(buffer.get(2), 1.0)
  @debug.assert_eq(buffer.get(3), 1.0)
}

///|
/// The response of a second-order filter by the formulas of the Audio EQ
/// Cookbook, in `Double`.
fn cookbook_response(
  mode : @dsp.FilterMode,
  turns : Double,
  q : Double,
  input : Array[Float],
) -> Array[Double] {
  let cosine = @math.cos(2.0 * @math.PI * turns)
  let alpha = @math.sin(2.0 * @math.PI * turns) / (2.0 * q)
  let (b0, b1, b2) = match mode {
    LowPass => ((1.0 - cosine) / 2.0, 1.0 - cosine, (1.0 - cosine) / 2.0)
    HighPass => ((1.0 + cosine) / 2.0, -1.0 - cosine, (1.0 + cosine) / 2.0)
    BandPass => (alpha, 0.0, -alpha)
  }
  let mut z1 = 0.0
  let mut z2 = 0.0
  input.map(x => {
    let x = x.to_double()
    let y = (b0 * x + z1) / (1.0 + alpha)
    z1 = b1 * x + 2.0 * cosine * y + z2
    z2 = b2 * x - (1.0 - alpha) * y
    y
  })
}

///|
test "prop: a filter has the response of the cookbook formulas" {
  @qc.quick_check_fn_error(
    fn(seed : UInt32) raise {
      let noise = @dsp.Noise(seed)
      let input = Array::makei(2000, _ => noise.tick())
      let rate = @dsp.SampleRate(48000.0)
      let hz = 10.0 * @math.pow(2350.0, (seed % 1000).to_double() / 999.0)
      let q = [0.0001, 0.3, 0.707, 2.0, 12.0][(seed / 1000 % 5).reinterpret_as_int()]
      for mode in [@dsp.LowPass, @dsp.HighPass, @dsp.BandPass] {
        let cutoff = @dsp.CutoffFrequency::hz(hz, rate)
        let filter = @dsp.Svf(q=@dsp.QFactor(q))
        for i, y in cookbook_response(mode, hz / 48000.0, q, input) {
          let error = (filter.tick_mode(input[i], cutoff~, mode~).to_double() -
          y).abs()
          assert_true(error < 5.0e-5, msg="\{hz} Hz q \{q} at \{i}: \{error}")
        }
      }
    },
    max_success=200,
  )
}

///|
test "QFactor takes a q from 0.0001 to 1000" {
  let refused = (q : Double) => {
    (Ok(@dsp.QFactor(q)) catch { e => Err(e) })
    is Err(@dsp.DspValueError::InvalidQFactor(got)) &&
    (got == q || (got.is_nan() && q.is_nan()))
  }
  assert_true(refused(5.0e-324))
  assert_true(refused(0.000099))
  assert_true(refused(0.0))
  assert_true(refused(1000.1))
  assert_true(refused(0.0 / 0.0))
  assert_true(refused(1.0 / 0.0))
  assert_true(@dsp.QFactor::is_valid(0.0001))
  assert_true(!@dsp.QFactor::is_valid(0.000099))
  ignore(@dsp.QFactor(0.0001))
  ignore(@dsp.QFactor(1000.0))
}

///|
test "a filter fades at the greatest resonance" {
  for rate in [44100.0, 192000.0] {
    let rate = @dsp.SampleRate(rate)
    let hzs : Array[Float] = [10.0, 20.0, 1000.0, 1.0e6]
    for hz in hzs {
      let cutoff = @dsp.CutoffFrequency::nearest_hz(hz, rate)
      let filter = @dsp.Svf(q=@dsp.QFactor(1000.0))
      // The loudest of each ten seconds, after a click.
      let mut before : Float = 1.0e9
      for part in 0..<4 {
        let mut peak : Float = 0.0
        for i in 0..<(rate.hz() * 10.0).to_int() {
          let x : Float = if part == 0 && i == 0 { 1.0 } else { 0.0 }
          peak = peak.max(filter.tick_mode(x, cutoff~, mode=LowPass).abs())
        }
        assert_true(peak == 0.0 || peak < 0.9 * before)
        before = peak
      }
    }
  }
}

///|
test "CutoffFrequency::hz refuses what a filter cannot play as asked" {
  for rate_hz in [1.0, 8000.0, 44100.0, 48000.0, 384000.0] {
    let rate = @dsp.SampleRate(rate_hz)
    let refused = (hz : Double) => {
      (Ok(@dsp.CutoffFrequency::hz(hz, rate)) catch { e => Err(e) })
      is Err(@dsp.DspValueError::InvalidCutoffFrequency(_))
    }
    assert_true(!refused(0.49 * rate_hz))
    assert_true(!refused(0.0001 * rate_hz))
    for
      hz in [
        0.49001 * rate_hz,
        0.5 * rate_hz,
        1.0e300,
        @double.infinity,
        0.0,
        -1.0,
        @double.not_a_number,
      ] {
      assert_true(refused(hz), msg="\{hz} Hz at \{rate_hz}")
    }
  }
}

///|
/// A filter of `case`'s mode, cutoff and Q, fed finite `before`, is silent for
/// `case`'s non-finite input, then filters `after` exactly as a fresh filter
/// with the same coefficients does.
fn filter_clears_on_non_finite(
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
  let filter = @dsp.Svf(q~)
  for x in raw_before {
    ignore(filter.tick_mode(finite(x), cutoff~, mode~))
  }
  guard filter.tick_mode(Float::from_double(poison), cutoff~, mode~) == 0.0 else {
    return false
  }
  let fresh = @dsp.Svf(q~)
  for x in raw_after {
    guard filter.tick_mode(finite(x), cutoff~, mode~) ==
      fresh.tick_mode(finite(x), cutoff~, mode~) else {
      return false
    }
  }
  filter.tick_mode(1.0, cutoff~, mode~) == fresh.tick_mode(1.0, cutoff~, mode~)
}

///|
test "prop: a non-finite input is silent and the filter goes on from a cleared state" {
  @qc.quick_check_fn((input : (UInt32, Array[Double], Array[Double])) => {
    filter_clears_on_non_finite(input) catch {
      _ => false
    }
  })
}

///|
test "samples too large for the filter are silent and clear it" {
  let cutoff = @dsp.CutoffFrequency::hz(12000.0, @dsp.SampleRate(48000.0))
  let q = @dsp.QFactor(10.0)
  for sign in [(1.0 : Float), -1.0] {
    let filter = @dsp.Svf(q~)
    let fresh = @dsp.Svf(q~)
    let mut out : Float = 1.0
    for _ in 0..<8 {
      out = filter.tick_mode(sign * 3.0e38, cutoff~, mode=LowPass)
      assert_true(out.is_finite())
      if out == 0.0 {
        break
      }
    }
    assert_eq(out, 0.0)
    for sample in ([0.25, -0.5, 1.0] : Array[Float]) {
      assert_eq(
        filter.tick_mode(sample, cutoff~, mode=LowPass),
        fresh.tick_mode(sample, cutoff~, mode=LowPass),
      )
    }
  }
}

///|
test "prop: filter block partitions match scalar samples and continuation" {
  @qc.quick_check_fn_error(fn(seed : UInt32) raise {
    let rate = @dsp.SampleRate(48000.0)
    let mode = [@dsp.LowPass, @dsp.HighPass, @dsp.BandPass][(seed % 3).reinterpret_as_int()]
    let cutoff = @dsp.CutoffFrequency::hz(
      440.0 + (seed % 7000).to_double(),
      rate,
    )
    let q = @dsp.QFactor(2.0)
    let scalar = @dsp.Svf(q~)
    let blocked = @dsp.Svf(q~)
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
        scalar.tick_mode(sample, cutoff~, mode~)
      })
      blocked.process_in_place(buffer.mut_view(end=count), cutoff~, mode~)
      for i in 0..<count {
        assert_eq(buffer.get(i), expected[i])
      }
    }
    for _ in 0..<2 {
      assert_eq(
        blocked.tick_mode(0.0, cutoff~, mode~),
        scalar.tick_mode(0.0, cutoff~, mode~),
      )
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
      let cutoff = @dsp.CutoffFrequency::hz(hz, @dsp.SampleRate(48000.0))
      let f = @dsp.Svf(q=@dsp.QFactor(q))
      ignore(f.tick_mode(1.0, cutoff~, mode=LowPass))
      for _ in 1..<n {
        ignore(f.tick_mode(0.0, cutoff~, mode=LowPass))
      }
      assert_true(
        (f.tick_mode(0.0, cutoff~, mode=LowPass).to_double() - expected).abs() <=
        w * 2.0e-3,
      )
    },
    max_success=40,
  )
}

///|
test "a cutoff that a signal gives is from 10 Hz to 0.49 of any sample rate" {
  let nan = Float::from_double(@double.not_a_number)
  let inf = Float::from_double(@double.infinity)
  for rate_hz in [8000.0, 48000.0, 384000.0] {
    let rate = @dsp.SampleRate(rate_hz)
    let play = cutoff => {
      let filter = @dsp.Svf(q=@dsp.QFactor(0.707))
      Array::makei(8, _ => filter.tick_mode(1.0, cutoff~, mode=LowPass))
    }
    let nearest = (hz : Float) => {
      play(@dsp.CutoffFrequency::nearest_hz(hz, rate))
    }
    for low in [(10.0 : Float), 0.0, -1.0, -inf, nan] {
      for i, y in nearest(low) {
        let exact = play(@dsp.CutoffFrequency::hz(10.0, rate))[i]
        assert_true((y - exact).abs() <= 1.0e-6 * exact)
      }
    }
    for high in [(200000.0 : Float), 1.0e9, inf] {
      assert_eq(
        nearest(high),
        play(@dsp.CutoffFrequency::hz(0.49 * rate_hz, rate)),
      )
    }
  }
}

///|
test "every output of a filter near the largest Float is finite" {
  let cutoff = @dsp.CutoffFrequency::nearest_hz(
    4800.0,
    @dsp.SampleRate(48000.0),
  )
  let noise = @dsp.Noise(3U)
  let loud = Array::makei(4000, _ => {
    let x = noise.tick()
    if x > 0.3 {
      (3.4e38 : Float)
    } else if x < -0.3 {
      -3.4e38
    } else {
      0.0
    }
  })
  for mode in [@dsp.LowPass, @dsp.HighPass, @dsp.BandPass] {
    for q in [0.1, 0.5, 10.0] {
      let filter = @dsp.Svf(q=@dsp.QFactor(q))
      assert_true(
        loud.all(x => filter.tick_mode(x, cutoff~, mode~).is_finite()),
      )
    }
  }
}
