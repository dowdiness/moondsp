///|
test "sine oscillator accumulates phase correctly" {
  let osc = @dsp.Oscillator()
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=4)
  let buf = @dsp.AudioBuffer::filled(4)
  osc.process_waveform(
    output=buf.mut_view(),
    waveform=@dsp.Waveform::Sine,
    step=@dsp.PhaseStep::from_hz(12000.0, ctx.sample_rate()),
  )
  // At 12 kHz / 48 kHz, phase advances 0.25 per sample (quarter cycle)
  // Sample 0 starts at phase 0.0 (output = sin(0) = 0), advances to 0.25
  // Sample 1 is at phase 0.25 = sin(2π * 0.25) = sin(π/2) ≈ 1.0
  inspect(buf.get(1) > 0.99 && buf.get(1) <= 1.0, content="true")
}

///|
test "property: a slow LFO tracks elapsed time in either direction within a unit per sample" {
  @qc.quick_check_fn_error((input : (UInt32, UInt32, UInt32)) => {
    let (a, b, c) = input
    let hz = [22050.0, 44100.0, 48000.0, 96000.0][(a % 4).reinterpret_as_int()]
    let rate = @dsp.SampleRate(hz)
    // Start in the upper half of a turn, where a binary32 accumulator
    // can lose a whole 1 mHz step (45 to 194 units). Stay away from
    // wraparound.
    let start = 0.5 + (b % 128).reinterpret_as_int().to_double() / 512.0
    let osc = @dsp.Oscillator()
    ignore(
      osc.tick_waveform(
        waveform=Saw,
        step=@dsp.PhaseStep::from_hz((start - 1.0) * hz, rate),
      ),
    )
    let freq = if c % 2 == 0 { 0.001 } else { -0.001 }
    let frames = 1 + (c % 509).reinterpret_as_int()
    let step = @dsp.PhaseStep::from_hz(freq, rate)
    for _ in 0..<frames {
      ignore(osc.tick_waveform(waveform=Saw, step~))
    }
    let travel = freq * frames.to_double() / hz
    // Every step, the first included, plays up to one unit (2⁻³² turn)
    // short of the turns asked for (ADR-0044 decision 1).
    let error = (osc.phase() - start - travel).abs()
    assert_true(error <= (frames + 1).to_double() * 0x1.0p-32)
  })
}

///|
test "saw oscillator produces distinct output from sine" {
  let osc_sine = @dsp.Oscillator()
  let osc_saw = @dsp.Oscillator()
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=4)
  let buf_sine = @dsp.AudioBuffer::filled(4)
  let buf_saw = @dsp.AudioBuffer::filled(4)
  osc_sine.process_waveform(
    output=buf_sine.mut_view(),
    waveform=@dsp.Waveform::Sine,
    step=@dsp.PhaseStep::from_hz(440.0, ctx.sample_rate()),
  )
  osc_saw.process_waveform(
    output=buf_saw.mut_view(),
    waveform=@dsp.Waveform::Saw,
    step=@dsp.PhaseStep::from_hz(440.0, ctx.sample_rate()),
  )
  assert_true(buf_sine.get(0) != buf_saw.get(0))
}

///|
test "oscillator tick matches process output" {
  let osc1 = @dsp.Oscillator()
  let osc2 = @dsp.Oscillator()
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=4)
  let buf = @dsp.AudioBuffer::filled(4)
  osc1.process_waveform(
    output=buf.mut_view(),
    waveform=@dsp.Waveform::Sine,
    step=@dsp.PhaseStep::from_hz(440.0, ctx.sample_rate()),
  )
  for i = 0; i < 4; i = i + 1 {
    let sample = osc2.tick_waveform(
      waveform=@dsp.Waveform::Sine,
      step=@dsp.PhaseStep::from_hz(440.0, @dsp.SampleRate(48000.0)),
    )
    assert_eq(buf.get(i), sample)
  }
}

///|
test "oscillator reset returns phase to zero" {
  let osc = @dsp.Oscillator()
  ignore(
    osc.tick_sine(step=@dsp.PhaseStep::from_hz(440.0, @dsp.SampleRate(48000.0))),
  )
  ignore(
    osc.tick_sine(step=@dsp.PhaseStep::from_hz(440.0, @dsp.SampleRate(48000.0))),
  )
  assert_true(osc.phase() > 0.0)
  osc.reset()
  assert_true(osc.phase() == 0.0)
}

///|
test "oscillator with zero frequency produces zero (sine)" {
  let osc = @dsp.Oscillator()
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=4)
  let buf = @dsp.AudioBuffer::filled(4)
  osc.process_waveform(
    output=buf.mut_view(),
    waveform=@dsp.Waveform::Sine,
    step=@dsp.PhaseStep::from_hz(0.0, ctx.sample_rate()),
  )
  for i = 0; i < 4; i = i + 1 {
    assert_true(buf.get(i) == 0.0)
  }
}

///|
test "prop: all waveforms output in [-1, 1]" {
  let ctx = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
  )
  @qc.quick_check_fn(
    fn(raw_freq : Double) {
      // A frequency that is not finite has no phase step: nothing to play.
      let step = @dsp.PhaseStep::from_hz(
        raw_freq.abs() * 19999.0 + 1.0,
        ctx.sample_rate(),
      ) catch {
        _ => return true
      }
      let osc = @dsp.Oscillator()
      let waveforms : FixedArray[@dsp.Waveform] = [
        @dsp.Waveform::Sine,
        @dsp.Waveform::Saw,
        @dsp.Waveform::Square,
        @dsp.Waveform::Triangle,
      ]
      for w = 0; w < waveforms.length(); w = w + 1 {
        osc.reset()
        let buf = @dsp.AudioBuffer::filled(128)
        osc.process_waveform(
          output=buf.mut_view(),
          waveform=waveforms[w],
          step~,
        )
        for i = 0; i < 128; i = i + 1 {
          if buf.get(i) < -1.0 || buf.get(i) > 1.0 {
            return false
          }
        }
      }
      true
    },
    max_success=100,
  )
}

///|
/// At 8 Hz every step below is exact: 1 Hz is 0.125 turns.
fn at_8hz(freq_hz : Double) -> @dsp.PhaseStep raise {
  @dsp.PhaseStep::from_hz(freq_hz, @dsp.SampleRate(8.0))
}

///|
test "steps a whole number of turns apart are the same step" {
  assert_eq(at_8hz(9.0), at_8hz(1.0))
  assert_eq(at_8hz(-7.0), at_8hz(1.0))
  assert_eq(at_8hz(8.0 * 1.0e6 + 1.0), at_8hz(1.0))
}

///|
test "a step is in [-0.5, 0.5) turns" {
  // The Nyquist frequency is half a turn either way, and folds to -0.5.
  assert_eq(at_8hz(4.0).turns(), -0.5)
  assert_eq(at_8hz(-4.0).turns(), -0.5)
  assert_eq(at_8hz(6.0).turns(), -0.25)
  assert_eq(at_8hz(-5.0).turns(), 0.375)
  // An odd integer above 2^52: rounding `turns + 0.5` would land a whole
  // turn off here.
  assert_eq(
    @dsp.PhaseStep::from_hz(4503599627370497.0, @dsp.SampleRate(1.0)).turns(),
    0.0,
  )
  // A step under one unit, the smallest negative one too, is zero.
  let tiny = -1UL.reinterpret_as_double()
  assert_eq(@dsp.PhaseStep::from_hz(tiny, @dsp.SampleRate(1.0)).turns(), 0.0)
  @qc.quick_check_fn(
    fn(freq_hz : Double) {
      let turns = (@dsp.PhaseStep::from_hz(freq_hz, @dsp.SampleRate(48000.0)) catch {
        _ => return true
      }).turns()
      turns >= -0.5 && turns < 0.5
    },
    max_success=1000,
  )
}

///|
test "a step plays the frequency that is heard: above Nyquist, its alias" {
  let rate = @dsp.SampleRate(48000.0)
  assert_eq(@dsp.PhaseStep::from_hz(30000.0, rate).freq_hz(rate), -18000.0)
  // 440 / 48000 · 2³² = 39370533.55 units, truncated.
  assert_eq(
    @dsp.PhaseStep::from_hz(440.0, rate).turns(),
    39370533.0 * 0x1.0p-32,
  )
}

///|
test "prop: a step is its turns truncated toward zero to whole units, modulo a turn" {
  @qc.quick_check_fn(
    (input : (UInt64, UInt64)) => {
      let rate = @dsp.SampleRate(any_double(input.1)) catch { _ => return true }
      let freq_hz = any_double(input.0)
      let step = @dsp.PhaseStep::from_hz(freq_hz, rate) catch {
        _ => return true
      }
      let turns = freq_hz / rate.hz()
      // The fraction of a turn, scaled exactly; |units| < 2³².
      let units = @math.trunc((turns - @math.trunc(turns)) * 0x1.0p32)
      let folded = if units >= 0x1.0p31 {
        units - 0x1.0p32
      } else if units < -0x1.0p31 {
        units + 0x1.0p32
      } else {
        units
      }
      step.turns() == folded * 0x1.0p-32
    },
    max_success=2000,
  )
}

///|
test "folding does not change what an oscillator plays" {
  let osc = @dsp.Oscillator()
  let step = @dsp.PhaseStep::from_hz(30000.0, @dsp.SampleRate(48000.0))
  for n in 0..<256 {
    let expected = @math.sin(2.0 * @math.PI * n.to_double() * 0.625)
    // The step is exact; the binary32 sine is within 2.1e-7 of sin.
    assert_true((osc.tick_sine(step~).to_double() - expected).abs() < 3.0e-7)
  }
}

///|
fn ratio(value : Double) -> @dsp.FrequencyRatio raise {
  @dsp.FrequencyRatio(value)
}

///|
test "scale gives the step of a frequency locked to a ratio of this one" {
  assert_eq(at_8hz(1.0).scale(ratio(3.0)), at_8hz(3.0))
  assert_eq(at_8hz(1.0).scale(ratio(0.5)), at_8hz(0.5))
  assert_eq(at_8hz(1.0).scale(ratio(-2.0)), at_8hz(-2.0))
  // Past the Nyquist frequency the scaled step folds like any other.
  assert_eq(at_8hz(3.0).scale(ratio(2.0)), at_8hz(6.0))
  assert_eq(at_8hz(4.0).scale(ratio(-1.0)), at_8hz(4.0))
}

///|
test "scale multiplies the frequency that is heard, not the one asked for" {
  // 30 kHz at 48 kHz is heard as -18 kHz, so half of it is -9 kHz, not
  // 15 kHz.
  let rate = @dsp.SampleRate(48000.0)
  let half = @dsp.PhaseStep::from_hz(30000.0, rate).scale(ratio(0.5))
  assert_eq(half.freq_hz(rate), -9000.0)
  assert_not_eq(half, @dsp.PhaseStep::from_hz(15000.0, rate))
}

///|
test "scale is total: every finite ratio gives a step in [-0.5, 0.5)" {
  let largest = 0x7FEFFFFFFFFFFFFFUL.reinterpret_as_double()
  for value in [largest, -largest] {
    let turns = at_8hz(4.0).scale(ratio(value)).turns()
    assert_true(turns >= -0.5 && turns < 0.5)
  }
  @qc.quick_check_fn(
    fn(pair : (Double, Double)) {
      let (freq_hz, value) = pair
      let step = @dsp.PhaseStep::from_hz(freq_hz, @dsp.SampleRate(48000.0)) catch {
        _ => return true
      }
      let turns = step.scale(ratio(value) catch { _ => return true }).turns()
      turns >= -0.5 && turns < 0.5
    },
    max_success=1000,
  )
}

///|
test "a ratio that is not finite is rejected" {
  for value in [0.0 / 0.0, 1.0 / 0.0, -1.0 / 0.0] {
    assert_true(
      (Ok(ratio(value)) catch { e => Err(e) }) is Err(@dsp.InvalidRatio(_)),
    )
  }
}

///|
test "prop: FrequencyRatio::from_valid scales as FrequencyRatio for every finite value" {
  @qc.quick_check_fn(
    (input : (UInt64, UInt64)) => {
      let value = any_double(input.0)
      let step = @dsp.PhaseStep::from_hz(
        any_double(input.1),
        @dsp.SampleRate(48000.0),
      ) catch {
        _ => return true
      }
      match (Ok(@dsp.FrequencyRatio(value)) catch { e => Err(e) }) {
        Ok(ratio) =>
          step.scale(@dsp.FrequencyRatio::from_valid(value)) ==
          step.scale(ratio)
        Err(_) => !@dsp.is_finite(value)
      }
    },
    max_success=1000,
  )
}

///|
test "panic FrequencyRatio::from_valid aborts on a non-finite value" {
  ignore(@dsp.FrequencyRatio::from_valid(1.0 / 0.0))
}

///|
test "FrequencyRatio derives Eq, Compare, and Debug" {
  let half = @dsp.FrequencyRatio::from_valid(0.5)
  let two = @dsp.FrequencyRatio::from_valid(2.0)
  let two_again = @dsp.FrequencyRatio::from_valid(2.0)
  assert_true(two == two_again)
  assert_true(half != two)
  @debug.assert_eq(two, two_again)
  assert_true(half < two)
  assert_true(two > half)
  assert_true(two <= two_again)
  assert_true(two >= two_again)
  assert_eq(Compare::compare(half, two), -1)
  assert_eq(Compare::compare(two, two_again), 0)
  assert_eq(Compare::compare(two, half), 1)
  assert_true(@debug.to_string(two).contains("2"))
  assert_not_eq(@debug.to_string(half), @debug.to_string(two))
}
