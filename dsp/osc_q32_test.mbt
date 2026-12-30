// Q0.32 phase, step and readout criteria (ADR-0044 decisions 1 to 3).

///|
const Q32_RATE : Double = 48000.0

///|
/// A sample rate of 1 Hz, so a frequency is its turns per sample.
fn one_hz() -> @dsp.SampleRate {
  @dsp.SampleRate(1.0) catch {
    _ => panic()
  }
}

///|
/// The step of `units` units: `units / 2³²` turns per sample.
fn units_step(units : Int32) -> @dsp.PhaseStep {
  double_step(units.to_double() * 0x1.0p-32)
}

///|
/// An oscillator at the phase `units / 2³²` turn.
fn at_phase(units : UInt32) -> @dsp.Oscillator {
  let osc = @dsp.Oscillator()
  ignore(osc.tick_sine(step=units_step(units.reinterpret_as_int())))
  osc
}

///|
fn exact_sine_turns(turns : Double) -> Double {
  @math.sin(2.0 * @math.PI * (turns - @math.floor(turns)))
}

///|
test "a 1 mHz phase moves every sample and advances 0.01 ± 1e-4 turn in 10 s at 48 kHz, in both directions" {
  let rate = @dsp.SampleRate(Q32_RATE)
  for freq in [0.001, -0.001] {
    let osc = at_phase(2147483648)
    let step = @dsp.PhaseStep::from_hz(freq, rate)
    let start = osc.phase()
    let mut stalled = false
    for _ in 0..<480000 {
      let before = osc.phase()
      ignore(osc.tick_sine(step~))
      stalled = stalled || osc.phase() == before
    }
    assert_false(stalled)
    assert_true((osc.phase() - start - freq * 10.0).abs() <= 1.0e-4)
  }
}

///|
test "the phase advances by exactly its steps' units, modulo a turn" {
  @qc.quick_check_fn((input : (UInt32, Array[Int32])) => {
    let osc = at_phase(input.0)
    let mut expected = input.0
    input.1.all(units => {
      ignore(osc.tick_sine(step=units_step(units)))
      expected = expected + units.reinterpret_as_uint()
      osc.phase() == expected.to_double() * 0x1.0p-32
    })
  })
}

///|
test "a Float step truncates as a Double one on both sides of half a turn" {
  let units = (turns : Float) => {
    (@dsp.PhaseStep::from_float_turns(turns).turns() * 0x1.0p32).to_int()
  }
  assert_eq(units(0.5), -2147483648)
  assert_eq(units(-0.5), -2147483648)
  // The largest binary32 below 1/2, and the next one above it.
  assert_eq(units(0.49999997), 2147483520)
  assert_eq(units(0.50000006), -2147483392)
  assert_eq(units(-3.75), 1073741824)
  assert_eq(units(3.75), -1073741824)
  assert_eq(units(Float::from_double(1.75 * 0x1.0p-32)), 1)
  assert_eq(units(Float::from_double(-1.75 * 0x1.0p-32)), -1)
  assert_eq(units(Float::from_double(0.4 * 0x1.0p-32)), 0)
}

///|
/// The step of `turns` per sample, converted in `Double`.
fn double_step(turns : Double) -> @dsp.PhaseStep {
  @dsp.PhaseStep::assume_valid_hz(turns, one_hz())
}

///|
test "a Float step is the Double step at every finite exponent, both signs" {
  // 257 mantissas, every 2^15th plus the largest, at each of the 254 finite
  // exponents and the subnormals, positive and negative.
  for exponent in 0U..<255U {
    for k in 0U..<=256U {
      let mantissa = if k == 256U { 0x7FFFFFU } else { k << 15 }
      for sign in [0U, 0x80000000U] {
        let turns = Float::reinterpret_from_uint(
          sign | (exponent << 23) | mantissa,
        )
        assert_eq(
          @dsp.PhaseStep::from_float_turns(turns),
          double_step(turns.to_double()),
        )
      }
    }
  }
}

///|
test "prop: a Float step is the Double step for every finite binary32" {
  @qc.quick_check_fn((bits : UInt32) => {
    let turns = Float::reinterpret_from_uint(bits)
    guard turns.is_finite() else { true }
    @dsp.PhaseStep::from_float_turns(turns) == double_step(turns.to_double())
  })
}

///|
test "a Float step that is not finite is a zero step: the phase holds" {
  for turns in [@float.not_a_number, @float.infinity, @float.neg_infinity] {
    assert_eq(@dsp.PhaseStep::from_float_turns(turns), units_step(0))
  }
}

///|
test "prop: a copy plays as its source, a reset oscillator as a new one, and an offset of 0 as none" {
  @qc.quick_check_fn((input : (UInt32, Array[Int32])) => {
    let source = at_phase(input.0)
    // Its next edge depends on this offset, which the copy must keep.
    ignore(
      source.tick_waveform_offset(
        waveform=Saw,
        step=units_step(0),
        phase_offset_turns=0.3,
      ),
    )
    let copy = @dsp.Oscillator()
    copy.copy_state_from(source)
    let offset = @dsp.Oscillator()
    offset.copy_state_from(source)
    let reset = @dsp.Oscillator()
    reset.copy_state_from(source)
    reset.reset()
    let fresh = @dsp.Oscillator()
    input.1.all(units => {
      let step = units_step(units)
      let played = source.tick_waveform(waveform=Saw, step~)
      played == copy.tick_waveform(waveform=Saw, step~) &&
      played ==
      offset.tick_waveform_offset(waveform=Saw, step~, phase_offset_turns=0.0) &&
      reset.tick_waveform(waveform=Saw, step~) ==
      fresh.tick_waveform(waveform=Saw, step~)
    })
  })
}

///|
/// Phases around each quarter turn and turn ends, and the extremes.
fn edge_phases() -> Array[UInt32] {
  let phases : Array[UInt32] = []
  for boundary in [0U, 1073741824U, 2147483648U, 3221225472U] {
    for k in 0U..<4U {
      phases.push(boundary + k)
      phases.push(boundary - k)
    }
  }
  phases
}

///|
/// Whether every waveform reads phase `units` within its bound of the
/// exact waveform at `x = units / 2³²` turn: the sine within 2.1e-7 of sin,
/// saw (2x − 1) and triangle within 2⁻²⁵, square exactly, all in [-1, 1].
fn reads_waveforms(units : UInt32) -> Bool {
  let x = units.to_double() * 0x1.0p-32
  let exact : Array[(@dsp.Waveform, Double, Double)] = [
    (Sine, exact_sine_turns(x), 2.1e-7),
    (Saw, 2.0 * x - 1.0, 0x1.0p-25),
    (Square, if x < 0.5 { 1.0 } else { -1.0 }, 0.0),
    (Triangle, if x < 0.5 { 4.0 * x - 1.0 } else { 3.0 - 4.0 * x }, 0x1.0p-25),
  ]
  exact.all(entry => {
    let (waveform, value, bound) = entry
    let out = at_phase(units).tick_waveform(waveform~, step=units_step(0))
    (out.to_double() - value).abs() <= bound && out >= -1.0 && out <= 1.0
  })
}

///|
test "every waveform reads its edge phases within its bound" {
  for units in edge_phases() {
    assert_true(reads_waveforms(units))
  }
}

///|
test "prop: every waveform reads any phase within its bound" {
  @qc.quick_check_fn(reads_waveforms, max_success=2000)
}

///|
/// 1/3-octave frequencies from 20 Hz to 18 kHz, 261.63 Hz, and their
/// negatives.
fn audio_frequencies() -> Array[Double] {
  let up = []
  for k in 0..<30 {
    let hz = 20.0 * @math.pow(2.0, k.to_double() / 3.0)
    if hz <= 18000.0 {
      up.push(hz)
    }
  }
  up.push(18000.0)
  up.push(261.63)
  [..up, ..up.map(hz => -hz)]
}

///|
test "an oscillator plays every audio frequency within 0.001 cent" {
  let rate = @dsp.SampleRate(Q32_RATE)
  for hz in audio_frequencies() {
    let osc = @dsp.Oscillator()
    let step = @dsp.PhaseStep::from_hz(hz, rate)
    // Over 48,000 samples, counting whole turns at each wrap.
    let mut turns = 0.0
    let mut previous = 0.0
    for _ in 0..<48000 {
      ignore(osc.tick_sine(step~))
      let now = osc.phase()
      if hz > 0.0 && now < previous {
        turns += 1.0
      } else if hz < 0.0 && now > previous {
        turns -= 1.0
      }
      previous = now
    }
    let played = (turns + previous) * Q32_RATE / 48000.0
    assert_true((1200.0 * @math.log2(played / hz)).abs() < 1.0e-3)
  }
}

///|
test "the sine's waveform error is at or below -140 dBc over 0.1 s" {
  let rate = @dsp.SampleRate(Q32_RATE)
  @cqc.check(
    (freq : AudioFreqHz) => {
      let hz = freq.0
      let osc = @dsp.Oscillator()
      let step = @dsp.PhaseStep::from_hz(hz, rate)
      let mut error = 0.0
      let mut power = 0.0
      for _ in 0..<4800 {
        let reference = exact_sine_turns(osc.phase())
        let out = osc.tick_sine(step~).to_double()
        error += (out - reference) * (out - reference)
        power += reference * reference
      }
      assert_true(10.0 * @math.log10(error / power) <= -140.0)
      true
    },
    observe=freq => {
      [
        @cqc.classify(freq.0 <= 20.0, "20 Hz floor"),
        @cqc.classify(freq.0 >= 18000.0, "18 kHz ceiling"),
      ]
    },
    count=30,
  )
}

///|
test "phase modulation reads the sine at phase + offset, modulo one turn, within 3e-7" {
  let rate = @dsp.SampleRate(Q32_RATE)
  let offsets : Array[Float] = [
    1.0e-9, -1.0e-9, 0.1, -0.1, 0.3, -0.3, 0.499999, -0.5, 0.5, 0.75, -0.75, 1.0,
    -1.0, 1.7, -1.7, 127.9, -127.9, 128.0, 200.25, -200.25, 1000000.25, -1000000.25,
    3.0e9,
  ]
  for hz in [261.63, -3000.0] {
    let osc = @dsp.Oscillator()
    let step = @dsp.PhaseStep::from_hz(hz, rate)
    for _ in 0..<40 {
      for offset in offsets {
        let o = offset.to_double()
        let phase = osc.phase()
        let out = osc.tick_sine_offset(
          step=units_step(0),
          phase_offset_turns=offset,
        )
        // An offset converts as a step does: up to one unit toward zero,
        // 1.5e-9 of sin.
        assert_true(
          (out.to_double() - exact_sine_turns(phase + (o - o.trunc()))).abs() <=
          3.0e-7,
        )
      }
      ignore(osc.tick_sine(step~))
    }
  }
}

///|
#derive(Debug)
priv struct AudioFreqHz(Double)

///|
impl @cqc.Arbitrary for AudioFreqHz with fn arbitrary(size, rs) {
  @cqc.frequency([
    (2, @cqc.pure(20.0)),
    (2, @cqc.pure(18000.0)),
    (6, @cqc.int_range(21, 17999, inclusive=true).map(hz => hz.to_double())),
  ])
  .map(hz => AudioFreqHz(hz))
  .run(size, rs)
}

///|
impl @cqc.Shrink for AudioFreqHz with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 20.0)
  .filter(d => d >= 0.0)
  .map(d => AudioFreqHz(20.0 + d))
}
