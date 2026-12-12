// Q0.32 phase, step and sine criteria.

///|
test "a 1 mHz Q0.32 phase advances 0.01 ± 1e-4 turn in 10 s at 48 kHz, moving every sample, in both directions" {
  for freq in [0.001, -0.001] {
    let osc = @float_voice.OscQ32()
    osc.set_phase_units(2147483648)
    let step = @float_voice.StepQ32::from_turns(freq / RATE)
    let start = osc.phase()
    let mut stalled = false
    for _ in 0..<480000 {
      let before = osc.phase_units()
      ignore(osc.tick_sine(step~))
      stalled = stalled || osc.phase_units() == before
    }
    assert_false(stalled)
    assert_true((osc.phase() - start - freq * 10.0).abs() <= 1.0e-4)
  }
}

///|
test "both step conversions truncate toward zero modulo 2^32, and fold whole turns away" {
  let half = @float_voice.StepQ32::from_turns(0.5)
  assert_eq(half.units(), -2147483648)
  assert_eq(half, @float_voice.StepQ32::from_turns(-0.5))
  assert_eq(
    @float_voice.StepQ32::from_turns(1.25),
    @float_voice.StepQ32::from_turns(0.25),
  )
  assert_eq(
    @float_voice.StepQ32::from_turns(-3.75),
    @float_voice.StepQ32::from_turns(0.25),
  )
  assert_eq(@float_voice.StepQ32::from_turns(1.75 / 4294967296.0).units(), 1)
  assert_eq(@float_voice.StepQ32::from_turns(-1.75 / 4294967296.0).units(), -1)
  assert_eq(@float_voice.StepQ32::from_turns(0.5 - 1.0e-12).units(), 2147483647)
  assert_eq(@float_voice.StepQ32::from_turns(0.4 / 4294967296.0).units(), 0)
}

///|
test "the Float conversion truncates the same way on both sides of half a turn" {
  let units = (turns : Float) => {
    @float_voice.StepQ32::from_turns_float(turns).units()
  }
  assert_eq(units(0.5), -2147483648)
  assert_eq(units(-0.5), -2147483648)
  // The largest binary32 below 1/2, and the next one above it.
  assert_eq(units(0.49999997), 2147483520)
  assert_eq(units(0.50000006), -2147483392)
  assert_eq(units(-3.75), 1073741824)
  assert_eq(units(3.75), -1073741824)
  assert_eq(units(Float::from_double(1.75 / 4294967296.0)), 1)
  assert_eq(units(Float::from_double(-1.75 / 4294967296.0)), -1)
}

///|
test "the Float conversion gives the prepared conversion's units at every finite exponent, both signs" {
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
          @float_voice.StepQ32::from_turns_float(turns),
          @float_voice.StepQ32::from_turns(turns.to_double()),
        )
      }
    }
  }
}

///|
test "the Float conversion on the audio path gives the prepared conversion's units on sampled binary32 values" {
  @qc.quick_check_fn((bits : UInt32) => {
    try {
      let turns = Float::reinterpret_from_uint(bits)
      guard turns.is_finite() else { true }
      @float_voice.StepQ32::from_turns_float(turns) ==
      @float_voice.StepQ32::from_turns(turns.to_double())
    } catch {
      _ => false
    }
  })
}

///|
test "a non-finite Float step is a zero step: the phase holds" {
  for turns in [@float.not_a_number, @float.infinity, @float.neg_infinity] {
    assert_eq(@float_voice.StepQ32::from_turns_float(turns).units(), 0)
  }
}

///|
test "a prepared step of NaN or infinite turns is refused as not finite" {
  for turns in [@double.not_a_number, @double.infinity, -@double.infinity] {
    assert_eq(
      refusal(() => ignore(@float_voice.StepQ32::from_turns(turns))),
      Some(NotFinite),
    )
  }
}

///|
test "an oscillator resets to phase 0, and a copy goes on from the copied phase" {
  let step = @float_voice.StepQ32::from_turns(0.013)
  let osc = @float_voice.OscQ32()
  osc.set_phase_units(1058644959)
  ignore(osc.tick_sine(step~))
  let copy = @float_voice.OscQ32()
  copy.copy_state_from(osc)
  assert_eq(copy.phase_units(), osc.phase_units())
  for _ in 0..<8 {
    assert_eq(copy.tick_sine(step~), osc.tick_sine(step~))
  }
  osc.reset()
  assert_eq(osc.phase_units(), 0)
}

///|
test "the Q0.32 sine stays within 3e-7 of sin across every fold boundary and a sweep" {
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
  let mut worst = 0.0
  for u in units {
    worst = worst.max(
      (@float_voice.sine_of_q32(u).to_double() -
      exact_sine(u.to_double() / 4294967296.0)).abs(),
    )
  }
  assert_true(worst <= 3.0e-7)
  inspect(@float_voice.sine_of_q32(0), content="0")
  inspect(@float_voice.sine_of_q32(2147483648), content="0")
  assert_eq(
    @float_voice.sine_of_q32(1073741824),
    -@float_voice.sine_of_q32(3221225472),
  )
  assert_true(@float_voice.sine_quarter(@float.not_a_number).is_nan())
}

///|
test "Q0.32 plays every audio frequency within 0.1 cent, like the Double phase" {
  let mut worst_q32 = 0.0
  let mut worst_double = 0.0
  for hz in audio_frequencies() {
    let fixed = @float_voice.OscQ32()
    let step = @float_voice.StepQ32::from_turns(hz / RATE)
    worst_q32 = worst_q32.max(
      cents(
        played_hz(
          48000,
          () => fixed.phase(),
          () => ignore(fixed.tick_sine(step~)),
          hz,
        ),
        hz,
      ),
    )
    let production = @dsp.Oscillator()
    let production_step = @dsp.PhaseStep::from_valid(hz, rate48())
    worst_double = worst_double.max(
      cents(
        played_hz(
          48000,
          () => production.phase(),
          () => ignore(production.tick_sine(step=production_step)),
          hz,
        ),
        hz,
      ),
    )
  }
  assert_true(worst_q32 < 0.1)
  assert_true(worst_double < 0.1)
  // Recorded: truncation errs by under one unit, 11.2 µHz.
  inspect(worst_q32 < 1.0e-3, content="true")
}

///|
/// The Q0.32 and production sines' waveform error at `hz` over 0.1 s.
fn q32_distortion(
  hz : Double,
) -> (Double, Double) raise @float_voice.InvalidSetting {
  let fixed = @float_voice.OscQ32()
  let step = @float_voice.StepQ32::from_turns(hz / RATE)
  let production = @dsp.Oscillator()
  let production_step = @dsp.PhaseStep::from_valid(hz, rate48())
  (
    distortion_db(4800, () => {
      let phase = fixed.phase()
      (phase, fixed.tick_sine(step~).to_double())
    }),
    distortion_db(4800, () => {
      let phase = production.phase()
      (phase, production.tick_sine(step=production_step).to_double())
    }),
  )
}

///|
test "the Q0.32 sine's waveform error is at or below -100 dBc over 0.1 s" {
  for hz in [20.0, 997.0, 18000.0] {
    let (q32, production) = q32_distortion(hz)
    assert_true(q32 <= -100.0)
    assert_true(production <= -100.0)
  }
}

///|
/// The offsets the phase-modulation checks read at, in turns.
fn pm_offsets() -> Array[Float] {
  [
    1.0e-9, -1.0e-9, 0.1, -0.1, 0.3, -0.3, 0.499999, -0.5, 0.5, 0.75, -0.75, 1.0,
    -1.0, 1.7, -1.7, 127.9, -127.9, 128.0, 200.25, -200.25, 1000000.25, -1000000.25,
    3.0e9,
  ]
}

///|
test "phase modulation reads the Q0.32 sine at phase + offset, modulo one turn, within 3e-7" {
  for hz in [261.63, -3000.0] {
    let osc = @float_voice.OscQ32()
    let step = @float_voice.StepQ32::from_turns(hz / RATE)
    let hold = @float_voice.StepQ32::of_units(0)
    for _ in 0..<40 {
      for offset in pm_offsets() {
        let o = offset.to_double()
        let phase = osc.phase()
        let out = osc.tick_sine_offset(step=hold, phase_offset_turns=offset)
        assert_true(
          (out.to_double() - exact_sine(phase + (o - o.trunc()))).abs() <=
          3.0e-7,
        )
      }
      ignore(osc.tick_sine(step~))
    }
  }
}

///|
test "a non-finite phase offset makes only that sample NaN" {
  let step = @float_voice.StepQ32::from_turns(440.0 / RATE)
  for offset in [@float.not_a_number, @float.infinity, @float.neg_infinity] {
    let hit = @float_voice.OscQ32()
    let clean = @float_voice.OscQ32()
    for _ in 0..<10 {
      ignore(hit.tick_sine(step~))
      ignore(clean.tick_sine(step~))
    }
    assert_true(hit.tick_sine_offset(step~, phase_offset_turns=offset).is_nan())
    ignore(clean.tick_sine(step~))
    assert_eq(hit.tick_sine(step~), clean.tick_sine(step~))
  }
}

///|
test "an offset of 0 reads the same samples as no offset" {
  let plain = @float_voice.OscQ32()
  let offset = @float_voice.OscQ32()
  let step = @float_voice.StepQ32::from_turns(0.0123)
  for _ in 0..<1000 {
    assert_eq(
      plain.tick_sine(step~),
      offset.tick_sine_offset(step~, phase_offset_turns=0.0),
    )
  }
}
