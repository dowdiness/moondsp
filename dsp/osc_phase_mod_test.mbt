///|
fn at_48k(freq_hz : Double) -> @dsp.PhaseStep raise {
  @dsp.PhaseStep::from_hz(freq_hz, @dsp.SampleRate(48000.0))
}

///|
test "the phase offset moves the read position and wraps" {
  // With no phase step the phase stays at 0, so the offset alone sets the
  // read position.
  let read = (offset : Float) => {
    @dsp.Oscillator().tick_sine_offset(
      step=at_48k(0.0),
      phase_offset_turns=offset,
    )
  }
  // The binary32 sine is within 2.1e-7 of sin (ADR-0044 decision 2).
  assert_true((read(0.25) - 1.0).abs() < 3.0e-7)
  assert_true((read(-0.25) + 1.0).abs() < 3.0e-7)
  assert_true(
    (read(0.125).to_double() - @math.sin(0.25 * @math.PI)).abs() < 3.0e-7,
  )
  // Offsets a whole number of turns apart read the same position.
  assert_eq(read(1.25), read(0.25))
  assert_eq(read(-0.75), read(0.25))
  assert_eq(read(-2.75), read(0.25))
}

///|
test "prop: whole-turn modulation preserves a nonzero carrier phase" {
  @qc.quick_check_fn_error(fn(bits : UInt32) raise {
    let hz = 6000.0 + (bits % 12000U).to_double()
    let offset = Float::reinterpret_from_uint(
      (bits & 0x807fffffU) | ((180U + bits % 75U) << 23),
    )
    let osc = @dsp.Oscillator()
    let blep = @dsp.BandLimitedOscillator()
    let advance = at_48k(hz)
    let step = at_48k(0.0)
    ignore(osc.tick_sine(step=advance))
    ignore(blep.tick_waveform(waveform=Saw, step=advance))
    assert_eq(
      osc.tick_waveform_offset(waveform=Saw, step~, phase_offset_turns=offset),
      osc.tick_waveform(waveform=Saw, step~),
    )
    assert_eq(
      blep.tick_waveform_offset(waveform=Saw, step~, phase_offset_turns=offset),
      blep.tick_waveform(waveform=Saw, step~),
    )
  })
}

///|
test "prop: subtracting whole turns preserves which side of a square edge is read" {
  let rate = @dsp.SampleRate(65536.0)
  let step = @dsp.PhaseStep::from_hz(0.0, rate)
  @qc.quick_check_fn_error(fn(bits : UInt32) raise {
    let fraction = (1U + bits % 127U).to_double() / 256.0
    let turns = (1U + bits % 4096U).to_double()
    for delta in [-0x1.0p-53, 0.0, 0x1.0p-53] {
      let phase = 0.5 + fraction + delta
      let advance = @dsp.PhaseStep::from_hz(phase * 32768.0, rate)
      let osc = @dsp.Oscillator()
      let blep = @dsp.BandLimitedOscillator()
      for _ in 0..<2 {
        ignore(osc.tick_sine(step=advance))
        ignore(blep.tick_waveform(waveform=Square, step=advance))
      }
      let expected : Float = if delta < 0.0 { 1.0 } else { -1.0 }
      for offset in [-fraction, -turns - fraction] {
        let phase_offset_turns = Float::from_double(offset)
        assert_eq(
          osc.tick_waveform_offset(waveform=Square, step~, phase_offset_turns~),
          expected,
        )
        assert_eq(
          blep.tick_waveform_offset(waveform=Square, step~, phase_offset_turns~),
          expected,
        )
      }
    }
  })
}

///|
test "the phase offset works for every waveform" {
  let read = (waveform : @dsp.Waveform) => {
    @dsp.Oscillator().tick_waveform_offset(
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
    ignore(plain.tick_sine(step~))
    ignore(
      modulated.tick_sine_offset(
        step~,
        phase_offset_turns=Float::from_double(3.0 * @math.sin(i.to_double())),
      ),
    )
  }
  assert_eq(modulated.phase(), plain.phase())
}

///|
test "a modulator driving the offset gives sin(2π·carrier + index·sin(2π·modulator))" {
  let sample_rate = 48000.0
  let freq = 252.7
  let turns_per_unit = Float::from_double(2.7 / (2.0 * @math.PI))
  let carrier_step = at_48k(freq)
  let modulator_step = at_48k(2.0 * freq)
  let carrier = @dsp.Oscillator()
  let modulator = @dsp.Oscillator()
  for n in 0..<512 {
    let modulation = modulator.tick_sine(step=modulator_step)
    let actual = carrier.tick_sine_offset(
      step=carrier_step,
      phase_offset_turns=turns_per_unit * modulation,
    )
    let t = n.to_double() / sample_rate
    let mod_ref = Float::from_double(@math.sin(2.0 * @math.PI * 2.0 * freq * t))
    let offset_ref = turns_per_unit * mod_ref
    let expected = @math.sin(
      2.0 * @math.PI * (freq * t + offset_ref.to_double()),
    )
    // Each step plays up to one unit (2⁻³² turn) slow, so after 512 samples
    // the carrier and the modulator each lag up to 512 units; with the
    // binary32 sines (2.1e-7) that is a few millionths. A wrong formula is
    // off by a share of 1.
    assert_true((actual.to_double() - expected).abs() < 1.0e-5)
  }
}

///|
test "a non-finite offset spoils only its own sample" {
  let osc = @dsp.Oscillator()
  let step = at_48k(12000.0)
  assert_true(
    osc.tick_sine_offset(step~, phase_offset_turns=0.0 / 0.0).is_nan(),
  )
  assert_eq(osc.phase(), 0.25)
  assert_true((osc.tick_sine(step~) - 1.0).abs() < 3.0e-7)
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
test "prop: PhaseStep::assume_valid_hz is PhaseStep for every finite frequency" {
  @qc.quick_check_fn(
    fn(bits : (UInt64, UInt64)) {
      let sample_rate = @dsp.SampleRate(any_double(bits.1)) catch {
        _ => return true
      }
      let freq_hz = any_double(bits.0)
      guard @dsp.is_finite(freq_hz) else { return true }
      (@dsp.PhaseStep::assume_valid_hz(freq_hz, sample_rate) ==
      @dsp.PhaseStep::from_hz(freq_hz, sample_rate)) catch {
        _ => false
      }
    },
    max_success=2000,
  )
}

///|
test "panic PhaseStep::assume_valid_hz aborts on a frequency that is not finite" {
  ignore(@dsp.PhaseStep::assume_valid_hz(0.0 / 0.0, @dsp.SampleRate(48000.0)))
}

///|
test "prop: phase modulated output stays in [-1, 1]" {
  @qc.quick_check_fn(
    fn(bits : UInt64) {
      let raw = any_double(bits)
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
          let offset = Float::from_double(raw * 37.0 + i.to_double() * 0.37)
          let out = osc.tick_waveform_offset(
            waveform~,
            step~,
            phase_offset_turns=offset,
          )
          if offset.is_finite() {
            guard out >= -1.0 && out <= 1.0 else { return false }
          } else if !out.is_nan() {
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
#derive(Debug, Arbitrary, Shrink)
priv enum WaveformChoice {
  Sine
  Saw
  Square
  Triangle
}

///|
fn WaveformChoice::to_waveform(self : WaveformChoice) -> @dsp.Waveform {
  match self {
    Sine => @dsp.Waveform::Sine
    Saw => @dsp.Waveform::Saw
    Square => @dsp.Waveform::Square
    Triangle => @dsp.Waveform::Triangle
  }
}

///|
#derive(Debug, Arbitrary, Shrink)
priv enum NonFiniteOffset {
  NaN
  PosInf
  NegInf
}

///|
fn NonFiniteOffset::to_float(self : NonFiniteOffset) -> Float {
  match self {
    NaN => (0.0 : Float) / 0.0
    PosInf => (1.0 : Float) / 0.0
    NegInf => (-1.0 : Float) / 0.0
  }
}

///|
#derive(Debug)
priv struct CarrierHz(Double)

///|
impl @cqc.Arbitrary for CarrierHz with fn arbitrary(size, rs) {
  CarrierHz(
    @cqc.int_range(20, 20019, inclusive=true)
    .map(hz => hz.to_double())
    .run(size, rs),
  )
}

///|
impl @cqc.Shrink for CarrierHz with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 20.0)
  .filter(d => d >= 0.0)
  .map(d => CarrierHz(20.0 + d))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct NonFinitePhaseCase {
  waveform : WaveformChoice
  offset : NonFiniteOffset
  hz : CarrierHz
}

///|
test "a non-finite phase offset returns NaN for every waveform including Square" {
  @cqc.check(
    (c : NonFinitePhaseCase) => {
      let waveform = c.waveform.to_waveform()
      let step = at_48k(c.hz.0)
      let osc = @dsp.Oscillator()
      let expected_phase = step.turns() - step.turns().floor()
      assert_true(
        osc
        .tick_waveform_offset(
          waveform~,
          step~,
          phase_offset_turns=c.offset.to_float(),
        )
        .is_nan(),
      )
      assert_true((osc.phase() - expected_phase).abs() < 1.0e-9)
      let next = osc.tick_waveform(waveform~, step~)
      assert_true(next.is_finite())
      true
    },
    observe=c => {
      [
        @cqc.classify(c.waveform is Square, "square"),
        @cqc.classify(c.offset is NaN, "NaN offset"),
        @cqc.classify(c.offset is PosInf || c.offset is NegInf, "Inf offset"),
      ]
    },
    count=100,
  )
}
