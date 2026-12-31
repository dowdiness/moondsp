///|
/// `bits` as a whole number from `low` to `high`.
fn int_between(bits : Int32, low : Int32, high : Int32) -> Int32 {
  let span = high - low + 1
  low + (bits % span + span) % span
}

///|
/// `bits` as a sample rate from 1 Hz to 384 kHz.
fn pitch_test_rate(bits : Int32) -> @dsp.SampleRate raise {
  @dsp.SampleRate(int_between(bits, 1, 384000).to_double())
}

///|
test "prop: every MIDI note gives the finite step of its frequency" {
  @qc.quick_check_fn((bits : Int32) => {
    let rate = pitch_test_rate(bits) catch { _ => return false }
    for number in 0..<=127 {
      let note = @pitch.MidiNote::assume_valid(number)
      let step = @dsp.PhaseStep::from_midi(note, rate)
      let wanted = @dsp.PhaseStep::from_hz(note.hz(), rate) catch {
        _ => return false
      }
      guard step == wanted && @dsp.is_finite(step.turns()) else { return false }
    }
    true
  })
}

///|
/// The step in units of 2⁻³² turn.
fn step_units(step : @dsp.PhaseStep) -> Int64 {
  (step.turns() * 4294967296.0).to_int64()
}

///|
test "from_midi: steps at the lowest and highest notes and around an octave" {
  // 440 / 48000 × 2³² = 39370533.76, and an octave up is 78741067.52: the
  // octave is taken before the step is cut to whole units, so note 81 is
  // not twice the step of note 69. Note 127 is above half of 22,050 Hz,
  // and folds.
  let notes : Array[Int32] = [0, 11, 12, 57, 69, 81, 120, 127]
  let wanted : Array[(Double, Array[Int64])] = [
    (
      22050.0,
      [
        1592507, 3006253, 3185014, 42852281, 85704562, 171409125, 1630727614, -1851636571,
      ],
    ),
    (
      32000.0,
      [
        1097337, 2071496, 2194674, 29527900, 59055800, 118111600, 1123673246, 1683607577,
      ],
    ),
    (
      44100.0,
      [
        796253, 1503126, 1592507, 21426140, 42852281, 85704562, 815363807, 1221665362,
      ],
    ),
    (
      48000.0,
      [
        731558, 1380997, 1463116, 19685266, 39370533, 78741067, 749115497, 1122405051,
      ],
    ),
  ]
  for row in wanted {
    let (hz, units) = row
    let rate = @dsp.SampleRate(hz)
    for i, number in notes {
      let step = @dsp.PhaseStep::from_midi(
        @pitch.MidiNote::assume_valid(number),
        rate,
      )
      assert_eq(step_units(step), units[i])
    }
  }
}

///|
test "from_midi: at four rates no rounding moves a step from its exact frequency" {
  // The frequency f has f¹² = 440¹² × 2^(n − 69), and the step is the whole
  // number u of units of 2⁻³² turn at or below f / rate × 2³², less whole
  // turns. In whole numbers, times 2⁶⁹:
  // (u × rate)¹² × 2⁶⁹ ≤ 440¹² × 2^(n + 384) < ((u + 1) × rate)¹² × 2⁶⁹.
  let twelve = @bigint.BigInt::from_int(12)
  let rates : Array[Int32] = [22050, 32000, 44100, 48000]
  for hz in rates {
    let rate = @dsp.SampleRate(hz.to_double())
    let per_unit = @bigint.BigInt::from_int(hz)
    for number in 0..<=127 {
      let note = @pitch.MidiNote::assume_valid(number)
      let units = (note.hz() / hz.to_double() * 4294967296.0).to_int64()
      let step = @dsp.PhaseStep::from_midi(note, rate)
      assert_eq(step_units(step), units.to_int().to_int64())
      let below = (@bigint.BigInt::from_int64(units) * per_unit).pow(twelve) <<
        69
      let above = (@bigint.BigInt::from_int64(units + 1) * per_unit).pow(twelve) <<
        69
      let frequency = @bigint.BigInt::from_int(440).pow(twelve) <<
        (number + 384)
      assert_true(below <= frequency && frequency < above)
    }
  }
}
