// Phase, PhaseStep and sine criteria for #458 stage B. Every tolerance here
// was fixed before the candidates were compared; see
// docs/performance/float-study/voice.md ("Criteria").

///|
const RATE : Double = 48000.0

///|
fn rate48() -> @dsp.SampleRate {
  @dsp.SampleRate(RATE) catch {
    _ => panic()
  }
}

///|
fn rate32() -> @dsp.SampleRate {
  @dsp.SampleRate(32000.0) catch {
    _ => panic()
  }
}

///|
/// `sin(2π·turns)` in `Double`: the reference for every sine.
fn exact_sine(turns : Double) -> Double {
  @math.sin(2.0 * @math.PI * (turns - @math.floor(turns)))
}

///|
/// The Q0.32 phase `units` in turns, exactly.
fn units_turns(units : UInt32) -> Double {
  units.to_double() / 4294967296.0
}

///|
/// Root-mean-square of `error` over that of `reference`, in dB.
fn ratio_db(error : Double, reference : Double) -> Double {
  10.0 * @math.log10(error / reference)
}

///|
/// One decimal place, for recorded measurements.
fn one_decimal(value : Double) -> String {
  let tenths = @math.round(value * 10.0)
  let sign = if tenths < 0.0 { "-" } else { "" }
  let tenths = tenths.abs().to_int()
  "\{sign}\{tenths / 10}.\{tenths % 10}"
}

///|
test "a 1 mHz phase advances 0.01 ± 1e-4 turn in 10 s at 48 kHz without stalling, in Double and Q0.32" {
  for freq in [0.001, -0.001] {
    let turns = freq / RATE
    let production = @dsp.Oscillator()
    // Start the Double phases at 0.5, where a binary32 phase stalls.
    ignore(
      production.tick_waveform(
        waveform=Saw,
        step=@dsp.PhaseStep::from_valid(0.5 * RATE, rate48()),
      ),
    )
    let production_step = @dsp.PhaseStep::from_valid(freq, rate48())
    let wide = @float_voice.OscDoubleNarrow()
    wide.set_phase(0.5)
    let fixed = @float_voice.OscQ32()
    fixed.set_phase_units(2147483648)
    let step = @float_voice.StepQ32::from_turns(turns)
    let mut stalled = false
    let start = (production.phase(), wide.phase(), fixed.phase())
    for _ in 0..<480000 {
      let before = (production.phase(), wide.phase(), fixed.phase_units())
      ignore(production.tick_waveform(waveform=Saw, step=production_step))
      ignore(wide.tick_sine(step=turns))
      ignore(fixed.tick_sine(step~))
      stalled = stalled ||
        production.phase() == before.0 ||
        wide.phase() == before.1 ||
        fixed.phase_units() == before.2
    }
    assert_false(stalled)
    let expected = freq * 10.0
    assert_true((production.phase() - start.0 - expected).abs() <= 1.0e-4)
    assert_true((wide.phase() - start.1 - expected).abs() <= 1.0e-4)
    assert_true((fixed.phase() - start.2 - expected).abs() <= 1.0e-4)
  }
}

///|
test "counterexample: a binary32 phase at 0.5 turn never moves at 1 mHz" {
  let osc = @float_voice.OscFloat()
  osc.set_phase(0.5)
  let step = Float::from_double(0.001 / RATE)
  for _ in 0..<480000 {
    ignore(osc.tick_sine(step~))
  }
  inspect(osc.phase(), content="0.5")
}

///|
test "Q0.32 steps fold whole turns away and round to the nearest unit" {
  let half = @float_voice.StepQ32::from_turns(0.5)
  assert_eq(half, @float_voice.StepQ32::from_turns(-0.5))
  assert_eq(half.units(), -2147483648)
  assert_eq(
    @float_voice.StepQ32::from_turns(1.25),
    @float_voice.StepQ32::from_turns(0.25),
  )
  assert_eq(
    @float_voice.StepQ32::from_turns(-3.75),
    @float_voice.StepQ32::from_turns(0.25),
  )
  assert_eq(@float_voice.StepQ32::from_turns(1.5 / 4294967296.0).units(), 2)
  assert_eq(@float_voice.StepQ32::from_turns(0.0).units(), 0)
  // Just below 1/2 rounds up to 2³¹ units, which is -1/2: the same phases.
  assert_eq(@float_voice.StepQ32::from_turns(0.5 - 1.0e-12), half)
}

///|
test "a Float step on the audio path converts to Q0.32 within one unit, folding outside [-1/2, 1/2)" {
  @qc.quick_check_fn((bits : UInt32) => {
    // Every binary32 in [-1/2, 1/2) and beyond, by its bits.
    let turns = Float::reinterpret_from_uint(bits)
    guard turns.is_finite() && turns.abs() < 1.0e6 else { true }
    let narrow = @float_voice.StepQ32::from_turns_float(turns).units()
    let wide = @float_voice.StepQ32::from_turns(turns.to_double()).units()
    let difference = (narrow - wide).abs()
    difference <= 1
  })
}

///|
/// The sine kernels' largest error against `sin` over `turns`.
fn kernel_errors(turns : Array[Double]) -> (Double, Double, Double) {
  let mut float_error = 0.0
  let mut double_error = 0.0
  let mut q32_error = 0.0
  for t in turns {
    let narrowed = Float::from_double(t)
    float_error = float_error.max(
      (@float_voice.sine_of_turns(narrowed).to_double() -
      exact_sine(narrowed.to_double())).abs(),
    )
    double_error = double_error.max(
      (@float_voice.sine_of_turns_double(t) - exact_sine(t)).abs(),
    )
    let units = (t * 4294967296.0)
      .round()
      .to_int64()
      .to_int()
      .reinterpret_as_uint()
    q32_error = q32_error.max(
      (@float_voice.sine_of_q32(units).to_double() -
      exact_sine(units_turns(units))).abs(),
    )
  }
  (float_error, double_error, q32_error)
}

///|
test "each sine kernel stays within its tolerance across every fold and wrap boundary" {
  let turns = []
  for boundary in [0.0, 0.25, 0.5, 0.75, 1.0] {
    for k in 0..<=64 {
      let offset = k.to_double() * 5.9604644775390625e-8
      turns.push(boundary + offset)
      turns.push(boundary - offset)
      turns.push(boundary + k.to_double() * 2.3283064365386963e-10)
      turns.push(boundary - k.to_double() * 2.3283064365386963e-10)
    }
  }
  for i in 0..<65536 {
    turns.push(i.to_double() / 65536.0)
  }
  let turns = turns.filter(t => t >= -0.5 && t <= 1.0)
  let (float_error, double_error, q32_error) = kernel_errors(turns)
  // Criteria: Float kernels within 3e-7 (5 ulp at 1), the Double polynomial
  // within 4e-9 (its 3.34e-9 minimax bound plus rounding).
  assert_true(float_error <= 3.0e-7)
  assert_true(q32_error <= 3.0e-7)
  assert_true(double_error <= 4.0e-9)
  // The folds are exact: zeros and the peak at the quarter turns.
  inspect(@float_voice.sine_of_turns(0.0), content="0")
  inspect(@float_voice.sine_of_turns(0.5), content="0")
  inspect(@float_voice.sine_of_turns(1.0), content="0")
  inspect(@float_voice.sine_of_q32(0), content="0")
  inspect(@float_voice.sine_of_q32(2147483648), content="0")
  assert_eq(@float_voice.sine_of_turns(0.25), -@float_voice.sine_of_turns(0.75))
  assert_eq(
    @float_voice.sine_of_q32(1073741824),
    -@float_voice.sine_of_q32(3221225472),
  )
  assert_true(@float_voice.sine_of_turns(@float.not_a_number).is_nan())
}

///|
/// 1/3-octave frequencies from 20 Hz to 18 kHz, and their negatives.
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
/// How far `played` Hz is from `asked` Hz, in cents.
fn cents(played : Double, asked : Double) -> Double {
  (1200.0 * @math.log2(played / asked)).abs()
}

///|
/// The frequency a phase actually plays over one second: whole turns counted
/// at each wrap, plus the fractional change.
fn played_hz(
  ticks : Int32,
  phase : () -> Double,
  tick : () -> Unit,
  direction : Double,
) -> Double {
  let start = phase()
  let mut turns = 0.0
  let mut previous = start
  for _ in 0..<ticks {
    tick()
    let now = phase()
    if direction > 0.0 && now < previous {
      turns += 1.0
    } else if direction < 0.0 && now > previous {
      turns -= 1.0
    }
    previous = now
  }
  (turns + previous - start) * RATE / ticks.to_double()
}

///|
test "Double and Q0.32 phases play every audio frequency within 0.1 cent" {
  let mut worst_double = 0.0
  let mut worst_q32 = 0.0
  for hz in audio_frequencies() {
    let turns = hz / RATE
    let wide = @float_voice.OscDoubleNarrow()
    let double_hz = played_hz(
      48000,
      () => wide.phase(),
      () => ignore(wide.tick_sine(step=turns)),
      hz,
    )
    let fixed = @float_voice.OscQ32()
    let step = @float_voice.StepQ32::from_turns(turns)
    let q32_hz = played_hz(
      48000,
      () => fixed.phase(),
      () => ignore(fixed.tick_sine(step~)),
      hz,
    )
    worst_double = worst_double.max(cents(double_hz, hz))
    worst_q32 = worst_q32.max(cents(q32_hz, hz))
  }
  assert_true(worst_double < 0.1)
  assert_true(worst_q32 < 0.1)
  // Recorded: the Q0.32 grid's worst error over these frequencies.
  inspect(worst_q32 < 1.0e-3, content="true")
}

///|
test "measured: a binary32 phase's frequency error across 20 Hz to 18 kHz" {
  let mut worst = 0.0
  let mut worst_hz = 0.0
  for hz in audio_frequencies() {
    let osc = @float_voice.OscFloat()
    let step = Float::from_double(hz / RATE)
    let played = played_hz(
      48000,
      () => osc.phase().to_double(),
      () => ignore(osc.tick_sine(step~)),
      hz,
    )
    let error = cents(played, hz)
    if error > worst {
      worst = error
      worst_hz = hz
    }
  }
  // The binary32 accumulator's rounding is biased per frequency, and the
  // bias does not average out over a second.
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
/// The waveform error of `count` sine samples against `sin` of the phase
/// each was read at, as root-mean-square error over the sine's, in dB: the
/// distortion of the waveform alone, apart from any phase drift.
fn distortion_db(count : Int32, sample : () -> (Double, Double)) -> Double {
  let mut error = 0.0
  let mut power = 0.0
  for _ in 0..<count {
    let (phase, out) = sample()
    let reference = exact_sine(phase)
    error += (out - reference) * (out - reference)
    power += reference * reference
  }
  ratio_db(error, power)
}

///|
/// Each oscillator's distortion at `hz` over 0.1 s: the production
/// `Oscillator`, the Double polynomial, Double narrowed, Float and Q0.32.
fn distortions(hz : Double) -> Array[Double] {
  let turns = hz / RATE
  let production = @dsp.Oscillator()
  let production_step = @dsp.PhaseStep::from_valid(hz, rate48())
  let poly = @float_voice.OscDoublePoly()
  let narrow = @float_voice.OscDoubleNarrow()
  let float = @float_voice.OscFloat()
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
test "every sine oscillator's waveform error is at or below -100 dBc over 0.1 s" {
  for hz in [20.0, 997.0, 18000.0] {
    let measured = distortions(hz)
    assert_true(measured.all(db => db <= -100.0))
  }
}

///|
test "measured: waveform error in dBc at 997 Hz (production, Double poly, Double narrowed, Float, Q0.32)" {
  inspect(
    distortions(997.0).map(one_decimal).join(" "),
    content=(
      #|-153.7 -153.6 -140.3 -145.4 -145.0
    ),
  )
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
test "phase modulation reads the sine at phase + offset, modulo one turn, for every oscillator" {
  for hz in [261.63, -3000.0] {
    let turns = hz / RATE
    let poly = @float_voice.OscDoublePoly()
    let narrow = @float_voice.OscDoubleNarrow()
    let float = @float_voice.OscFloat()
    let float_step = Float::from_double(turns)
    let fixed = @float_voice.OscQ32()
    let step = @float_voice.StepQ32::from_turns(turns)
    for _ in 0..<40 {
      for offset in pm_offsets() {
        let o = offset.to_double()
        let expect = (phase : Double) => exact_sine(phase + (o - o.trunc()))
        // Criteria: 1e-7 for the Double polynomial (its output rounds to
        // Float), 5e-7 where the read phase or the polynomial is binary32.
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
        assert_true(
          (fixed
          .tick_sine(
            step=@float_voice.StepQ32::of_units(0),
            phase_offset_turns=offset,
          )
          .to_double() -
          expect(fixed.phase())).abs() <=
          5.0e-7,
        )
      }
      ignore(poly.tick_sine(step=turns))
      ignore(narrow.tick_sine(step=turns))
      ignore(float.tick_sine(step=float_step))
      ignore(fixed.tick_sine(step~))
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
    assert_true(hit.tick_sine(step~, phase_offset_turns=offset).is_nan())
    ignore(clean.tick_sine(step~))
    assert_eq(hit.tick_sine(step~), clean.tick_sine(step~))
    let float = @float_voice.OscFloat()
    assert_true(float.tick_sine(step=0.01, phase_offset_turns=offset).is_nan())
    let narrow = @float_voice.OscDoubleNarrow()
    assert_true(narrow.tick_sine(step=0.01, phase_offset_turns=offset).is_nan())
  }
}

///|
test "panic: a Q0.32 step of NaN turns" {
  ignore(@float_voice.StepQ32::from_turns(@double.not_a_number))
}

///|
test "a non-finite Float step on the audio path is a zero step: the phase holds" {
  for turns in [@float.not_a_number, @float.infinity, @float.neg_infinity] {
    inspect(@float_voice.StepQ32::from_turns_float(turns).units(), content="0")
  }
}
