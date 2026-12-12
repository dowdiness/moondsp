// The comparison oscillators: what each change alone does to the sine.

///|
test "counterexample: a binary32 phase at 0.5 turn never moves at 1 mHz" {
  let osc = @study.OscFloat()
  osc.set_phase(0.5)
  let step = Float::from_double(0.001 / RATE)
  for _ in 0..<480000 {
    ignore(osc.tick_sine(step~))
  }
  inspect(osc.phase(), content="0.5")
}

///|
test "the Float and Double polynomials stay within 3e-7 and 5e-8 of sin across every fold and wrap boundary" {
  let turns = []
  for boundary in [0.0, 0.25, 0.5, 0.75, 1.0] {
    for k in 0..<=64 {
      let offset = k.to_double() * 5.9604644775390625e-8
      turns.push(boundary + offset)
      turns.push(boundary - offset)
    }
  }
  for i in 0..<65536 {
    turns.push(i.to_double() / 65536.0)
  }
  let mut float_error = 0.0
  let mut double_error = 0.0
  for t in turns.filter(t => t >= -0.5 && t <= 1.0) {
    let narrowed = Float::from_double(t)
    float_error = float_error.max(
      (@study.sine_of_turns(narrowed).to_double() -
      exact_sine(narrowed.to_double())).abs(),
    )
    double_error = double_error.max(
      (@study.sine_of_turns_double(t) - exact_sine(t)).abs(),
    )
  }
  assert_true(float_error <= 3.0e-7)
  // The candidate's binary32 coefficients in exact arithmetic: 4.93e-8.
  assert_true(double_error <= 5.0e-8)
  inspect(@study.sine_of_turns(0.5), content="0")
  inspect(@study.sine_of_turns(1.0), content="0")
}

///|
test "measured: a binary32 phase's worst frequency error across 20 Hz to 18 kHz, in millicents, and where" {
  let mut worst = 0.0
  let mut worst_hz = 0.0
  for hz in audio_frequencies() {
    let osc = @study.OscFloat()
    let step = Float::from_double(hz / RATE)
    let error = cents(
      played_hz(
        48000,
        () => osc.phase().to_double(),
        () => ignore(osc.tick_sine(step~)),
        hz,
      ),
      hz,
    )
    if error > worst {
      worst = error
      worst_hz = hz
    }
  }
  inspect(
    one_decimal(worst * 1000.0),
    content=(
      #|60.3
    ),
  )
  inspect(
    one_decimal(worst_hz),
    content=(
      #|20.0
    ),
  )
}

///|
/// Each oscillator's waveform error at `hz` over 0.1 s, in dBc: the pinned
/// pre-C2 Double `Oscillator`, the Double phase read through the Double polynomial, the
/// Double phase narrowed once for the Float polynomial, a binary32 phase,
/// and the Q0.32 candidate.
fn distortions(hz : Double) -> Array[Double] raise @float_voice.InvalidSetting {
  let turns = hz / RATE
  let production = @study.OscDouble()
  let production_step = @study.step_turns(hz, RATE)
  let poly = @study.OscDoublePoly()
  let narrow = @study.OscDoubleNarrow()
  let float = @study.OscFloat()
  let float_step = Float::from_double(turns)
  let fixed = @float_voice.OscQ32()
  let step = @float_voice.StepQ32::from_turns(turns)
  [
    distortion_db(4800, () => {
      let phase = production.phase()
      (phase, production.tick_sine(step=production_step).to_double())
    }),
    distortion_db(4800, () => {
      let phase = poly.phase()
      (phase, poly.tick_sine(step=turns).to_double())
    }),
    distortion_db(4800, () => {
      let phase = narrow.phase()
      (phase, narrow.tick_sine(step=turns).to_double())
    }),
    distortion_db(4800, () => {
      let phase = float.phase().to_double()
      (phase, float.tick_sine(step=float_step).to_double())
    }),
    distortion_db(4800, () => {
      let phase = fixed.phase()
      (phase, fixed.tick_sine(step~).to_double())
    }),
  ]
}

///|
test "every oscillator's waveform error is at or below -100 dBc over 0.1 s" {
  for hz in [20.0, 997.0, 18000.0] {
    assert_true(distortions(hz).all(db => db <= -100.0))
  }
}

///|
test "measured: waveform error in dBc at 20 Hz, 997 Hz and 18 kHz (production, Double poly, Double narrowed, Float, Q0.32)" {
  inspect(
    distortions(20.0).map(one_decimal).join(" "),
    content=(
      #|-153.3 -147.9 -145.1 -145.4 -145.2
    ),
  )
  inspect(
    distortions(997.0).map(one_decimal).join(" "),
    content=(
      #|-153.7 -147.5 -145.1 -145.4 -145.1
    ),
  )
  inspect(
    distortions(18000.0).map(one_decimal).join(" "),
    content=(
      #|-158.3 -147.2 -147.2 -147.2 -147.2
    ),
  )
}

///|
test "measured: a Double phase's 1 mHz advance in 10 s from 0.5 turn, and Q0.32's from 0" {
  let narrow = @study.OscDoubleNarrow()
  narrow.set_phase(0.5)
  let fixed = @float_voice.OscQ32()
  let step = @float_voice.StepQ32::from_turns(0.001 / RATE)
  for _ in 0..<480000 {
    ignore(narrow.tick_sine(step=0.001 / RATE))
    ignore(fixed.tick_sine(step~))
  }
  inspect(
    one_decimal((narrow.phase() - 0.5) * 1.0e7),
    content=(
      #|100000.0
    ),
  )
  inspect(
    one_decimal(fixed.phase() * 1.0e7),
    content=(
      #|99465.3
    ),
  )
}

///|
test "phase modulation reads each comparison oscillator at phase + offset, modulo one turn" {
  let offsets : Array[Float] = [
    1.0e-9, -0.3, 0.499999, -0.5, 0.75, 1.7, -127.9, 200.25, 1000000.25, 3.0e9,
  ]
  let poly = @study.OscDoublePoly()
  let narrow = @study.OscDoubleNarrow()
  let float = @study.OscFloat()
  for _ in 0..<40 {
    for offset in offsets {
      let o = offset.to_double()
      let expect = (phase : Double) => exact_sine(phase + (o - o.trunc()))
      assert_true(
        (poly.tick_sine(step=0.0, phase_offset_turns=offset).to_double() -
        expect(poly.phase())).abs() <=
        1.0e-7,
      )
      assert_true(
        (narrow.tick_sine(step=0.0, phase_offset_turns=offset).to_double() -
        expect(narrow.phase())).abs() <=
        5.0e-7,
      )
      assert_true(
        (float.tick_sine(step=0.0, phase_offset_turns=offset).to_double() -
        expect(float.phase().to_double())).abs() <=
        5.0e-7,
      )
    }
    ignore(poly.tick_sine(step=0.0123))
    ignore(narrow.tick_sine(step=0.0123))
    ignore(float.tick_sine(step=0.0123))
  }
}
