///|
fn at_48k(freq_hz : Double) -> @dsp.PhaseStep raise {
  @dsp.PhaseStep(freq_hz, @dsp.SampleRate(48000.0))
}

///|
test "the phase offset moves the read position and wraps" {
  // With no phase step the phase stays at 0, so the offset alone sets the
  // read position.
  let read = (offset : Double) => {
    @dsp.Oscillator().tick(step=at_48k(0.0), phase_offset_turns=offset)
  }
  assert_true((read(0.25) - 1.0).abs() < 1.0e-12)
  assert_true((read(-0.25) + 1.0).abs() < 1.0e-12)
  assert_true((read(0.125) - @math.sin(0.25 * @math.PI)).abs() < 1.0e-12)
  // Offsets a whole number of turns apart read the same position.
  assert_eq(read(1.25), read(0.25))
  assert_eq(read(-0.75), read(0.25))
  assert_eq(read(-2.75), read(0.25))
}

///|
test "the phase offset works for every waveform" {
  let read = (waveform : @dsp.Waveform) => {
    @dsp.Oscillator().tick_waveform(
      waveform~,
      step=at_48k(0.0),
      phase_offset_turns=0.25,
    )
  }
  assert_eq(read(@dsp.Waveform::Saw), -0.5)
  assert_eq(read(@dsp.Waveform::Square), 1.0)
  assert_eq(read(@dsp.Waveform::Triangle), 0.0)
}

///|
test "modulation does not accumulate in the phase" {
  let step = at_48k(330.0)
  let plain = @dsp.Oscillator()
  let modulated = @dsp.Oscillator()
  for i in 0..<500 {
    ignore(plain.tick(step~))
    ignore(
      modulated.tick(step~, phase_offset_turns=3.0 * @math.sin(i.to_double())),
    )
  }
  assert_eq(modulated.phase(), plain.phase())
}

///|
test "a modulator driving the offset gives sin(2π·carrier + index·sin(2π·modulator))" {
  let sample_rate = 48000.0
  let freq = 252.7
  let index = 2.7
  let carrier_step = at_48k(freq)
  let modulator_step = at_48k(2.0 * freq)
  let carrier = @dsp.Oscillator()
  let modulator = @dsp.Oscillator()
  for n in 0..<512 {
    let modulation = modulator.tick(step=modulator_step)
    let actual = carrier.tick(
      step=carrier_step,
      phase_offset_turns=index * modulation / (2.0 * @math.PI),
    )
    let t = n.to_double() / sample_rate
    let expected = @math.sin(
      2.0 * @math.PI * freq * t +
      index * @math.sin(2.0 * @math.PI * 2.0 * freq * t),
    )
    assert_true((actual - expected).abs() < 1.0e-9)
  }
}

///|
test "a non-finite offset spoils only its own sample" {
  let osc = @dsp.Oscillator()
  let step = at_48k(12000.0)
  assert_true(osc.tick(step~, phase_offset_turns=0.0 / 0.0).is_nan())
  assert_eq(osc.phase(), 0.25)
  assert_true((osc.tick(step~) - @math.sin(0.5 * @math.PI)).abs() < 1.0e-12)
}

///|
test "a frequency that is not finite has no phase step" {
  for freq_hz in [0.0 / 0.0, 1.0 / 0.0, -1.0 / 0.0] {
    let result : Result[@dsp.PhaseStep, Error] = Ok(at_48k(freq_hz)) catch {
      e => Err(e)
    }
    assert_true(result is Err(@dsp.InvalidFrequency(_)))
  }
}

///|
fn any_double(bits : UInt64) -> Double {
  match bits % 8UL {
    0UL => 1.0 / 0.0
    1UL => -1.0 / 0.0
    2UL => 0.0 / 0.0
    3UL => ((bits >> 3) % 200001UL).to_double() - 100000.0
    _ => bits.reinterpret_as_double()
  }
}

///|
test "prop: PhaseStep::or_abort is PhaseStep for every finite frequency" {
  @qc.quick_check_fn(
    fn(bits : (UInt64, UInt64)) {
      let sample_rate = @dsp.SampleRate(any_double(bits.1)) catch {
        _ => return true
      }
      let freq_hz = any_double(bits.0)
      guard @dsp.is_finite(freq_hz) else { return true }
      (@dsp.PhaseStep::or_abort(freq_hz, sample_rate) ==
      @dsp.PhaseStep(freq_hz, sample_rate)) catch {
        _ => false
      }
    },
    max_success=2000,
  )
}

///|
test "panic PhaseStep::or_abort aborts on a frequency that is not finite" {
  ignore(@dsp.PhaseStep::or_abort(0.0 / 0.0, @dsp.SampleRate(48000.0)))
}

///|
test "prop: phase modulated output stays in [-1, 1]" {
  @qc.quick_check_fn(
    fn(raw : Double) {
      // A frequency that is not finite has no phase step: nothing to play.
      let step = at_48k(raw.abs() * 19999.0 + 1.0) catch { _ => return true }
      let waveforms : FixedArray[@dsp.Waveform] = [
        @dsp.Waveform::Sine,
        @dsp.Waveform::Saw,
        @dsp.Waveform::Square,
        @dsp.Waveform::Triangle,
      ]
      for waveform in waveforms {
        let osc = @dsp.Oscillator()
        for i = 0; i < 128; i = i + 1 {
          let out = osc.tick_waveform(
            waveform~,
            step~,
            phase_offset_turns=raw * 37.0 + i.to_double() * 0.37,
          )
          if out < -1.0 || out > 1.0 {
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
test "a non-finite phase offset returns NaN for every waveform including Square" {
  let step = at_48k(12000.0)
  let waveforms : Array[@dsp.Waveform] = [
    @dsp.Waveform::Sine,
    @dsp.Waveform::Saw,
    @dsp.Waveform::Square,
    @dsp.Waveform::Triangle,
  ]
  let offsets : Array[Double] = [
    @double.not_a_number, @double.infinity, @double.neg_infinity,
  ]
  for waveform in waveforms {
    for offset in offsets {
      let osc = @dsp.Oscillator()
      assert_true(
        osc.tick_waveform(waveform~, step~, phase_offset_turns=offset).is_nan(),
      )
      assert_eq(osc.phase(), 0.25)
      let next = osc.tick_waveform(waveform~, step~)
      assert_true(@dsp.is_finite(next))
    }
  }
}
