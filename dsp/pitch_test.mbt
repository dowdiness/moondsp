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
test "prop: note 69 plus k octaves is exactly 440 Hz times 2^k" {
  @qc.quick_check_fn((bits : Int32) => {
    let octaves = int_between(bits, -8, 8)
    let mut expected = 440.0
    for _ in 0..<octaves.abs() {
      expected = if octaves > 0 { expected * 2.0 } else { expected / 2.0 }
    }
    @dsp.midi_to_hz((69 + 12 * octaves).to_double()) == expected
  })
}

///|
test "prop: one semitone up multiplies the frequency by 2^(1/12)" {
  let semitone = 1.0594630943592953
  @qc.quick_check_fn(
    (input : (Int32, Int32)) => {
      let (bits, fraction) = input
      let pitch = int_between(bits, -200, 300).to_double() +
        int_between(fraction, 0, 999).to_double() / 1000.0
      let ratio = @dsp.midi_to_hz(pitch + 1.0) / @dsp.midi_to_hz(pitch)
      (ratio - semitone).abs() <= 1.0e-14 * semitone
    },
    max_success=1000,
  )
}

///|
test "prop: hz_to_midi undoes midi_to_hz, and midi_to_hz undoes hz_to_midi" {
  @qc.quick_check_fn(
    (input : (Int32, Int32)) => {
      let (bits, fraction) = input
      let pitch = int_between(bits, -100, 250).to_double() +
        int_between(fraction, 0, 999).to_double() / 1000.0
      let hz = int_between(bits, 1, 40000).to_double() +
        int_between(fraction, 0, 999).to_double() / 1000.0
      (@dsp.hz_to_midi(@dsp.midi_to_hz(pitch)) - pitch).abs() <= 1.0e-12 &&
      (@dsp.midi_to_hz(@dsp.hz_to_midi(hz)) - hz).abs() <= 1.0e-13 * hz
    },
    max_success=1000,
  )
}

///|
test "prop: every MIDI note gives the finite step of its frequency" {
  @qc.quick_check_fn((bits : Int32) => {
    let rate = pitch_test_rate(bits) catch { _ => return false }
    for number in 0..<=127 {
      let note = @pitch.MidiNote::assume_valid(number)
      let step = @dsp.PhaseStep::from_midi(note, rate)
      let wanted = @dsp.PhaseStep::from_hz(
        @dsp.midi_to_hz(number.to_double()),
        rate,
      ) catch {
        _ => return false
      }
      guard step == wanted && @dsp.is_finite(step.turns()) else { return false }
    }
    true
  })
}

///|
test "prop: twelve semitones up is exactly twice the frequency" {
  @qc.quick_check_fn(
    (input : (Int32, Int32)) => {
      let (bits, eighths) = input
      // Eighths of a semitone are exact, and so is the pitch twelve above.
      let pitch = int_between(bits, -200, 300).to_double() +
        int_between(eighths, 0, 7).to_double() / 8.0
      @dsp.midi_to_hz(pitch + 12.0) == 2.0 * @dsp.midi_to_hz(pitch)
    },
    max_success=1000,
  )
}

///|
test "midi_to_hz: a pitch too far has the limit of its frequency" {
  assert_eq(@dsp.midi_to_hz(1.0e300), @double.infinity)
  assert_eq(@dsp.midi_to_hz(@double.infinity), @double.infinity)
  assert_eq(@dsp.midi_to_hz(-1.0e300), 0.0)
  assert_eq(@dsp.midi_to_hz(@double.neg_infinity), 0.0)
  assert_true(@dsp.midi_to_hz(@double.not_a_number).is_nan())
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
test "midi_to_hz: a whole pitch is the nearest Double to its frequency" {
  // 440 / √2 = 311.12698372208091…, and 440 × 2^(−9/12) = 261.62556530059863…
  assert_eq(@dsp.midi_to_hz(63.0), 311.1269837220809)
  assert_eq(@dsp.midi_to_hz(60.0), 261.6255653005986)
  assert_eq(@dsp.midi_to_hz(69.0), 440.0)
  assert_eq(@dsp.midi_to_hz(-3.0), 6.875)
}

///|
test "midi_to_hz: no Double is nearer to the frequency of a note from 60 to 71" {
  // The frequency f has f¹² = 440¹² × 2^(n − 69). A Double from 256 to 512
  // is m × 2⁻⁴⁴ for a whole m, and it is the nearest when f is between
  // (2m − 1) × 2⁻⁴⁵ and (2m + 1) × 2⁻⁴⁵. In whole numbers, times 2⁵⁴⁹:
  // (2m − 1)¹² × 2⁹ < 440¹² × 2^(n − 60 + 540) < (2m + 1)¹² × 2⁹.
  let twelve = @bigint.BigInt::from_int(12)
  let one = @bigint.BigInt::from_int(1)
  for in_octave in 0..<12 {
    let bits = @dsp.midi_to_hz((60 + in_octave).to_double()).reinterpret_as_uint64()
    assert_eq(bits >> 52, 1031)
    let m = @bigint.BigInt::from_uint64(
      (bits & 0xFFFFFFFFFFFFFUL) | (1UL << 52),
    )
    let below = (m + m - one).pow(twelve) << 9
    let above = (m + m + one).pow(twelve) << 9
    let frequency = @bigint.BigInt::from_int(440).pow(twelve) <<
      (in_octave + 540)
    assert_true(below < frequency && frequency < above)
  }
}

///|
test "from_cents: an octave is 1200 cents, exactly" {
  assert_eq(@dsp.FrequencyRatio::from_cents(0.0), @dsp.FrequencyRatio(1.0))
  assert_eq(@dsp.FrequencyRatio::from_cents(1200.0), @dsp.FrequencyRatio(2.0))
  assert_eq(@dsp.FrequencyRatio::from_cents(-2400.0), @dsp.FrequencyRatio(0.25))
}

///|
test "from_cents: 700 cents above a note is the note seven semitones up" {
  // `scale` is within the ratio plus one units of the exact multiple.
  let rate = @dsp.SampleRate(48000.0)
  let fifth = @dsp.FrequencyRatio::from_cents(700.0)
  for number in 0..<=120 {
    let scaled = @dsp.PhaseStep::from_midi(
      @pitch.MidiNote::assume_valid(number),
      rate,
    ).scale(fifth)
    let wanted = @dsp.PhaseStep::from_midi(
      @pitch.MidiNote::assume_valid(number + 7),
      rate,
    )
    assert_true((step_units(scaled) - step_units(wanted)).abs() <= 3)
  }
}

///|
test "from_cents: cents with no finite ratio are refused" {
  let refused = (cents : Double) => {
    try @dsp.FrequencyRatio::from_cents(cents) catch {
      InvalidRatio(_) => true
      _ => false
    } noraise {
      _ => false
    }
  }
  assert_true(refused(@double.not_a_number))
  assert_true(refused(@double.infinity))
  assert_true(refused(1.0e9))
}

///|
test "from_cents: cents too far down are the ratio 0" {
  let none = @dsp.FrequencyRatio(0.0)
  assert_eq(@dsp.FrequencyRatio::from_cents(@double.neg_infinity), none)
  assert_eq(@dsp.FrequencyRatio::from_cents(-1.0e9), none)
}

///|
test "midi_to_hz: the limits are reached before the farthest pitch" {
  assert_eq(@dsp.midi_to_hz(999999.5), @double.infinity)
  assert_eq(@dsp.midi_to_hz(-999999.5), 0.0)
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
      let units = (@dsp.midi_to_hz(number.to_double()) /
      hz.to_double() *
      4294967296.0).to_int64()
      let step = @dsp.PhaseStep::from_midi(
        @pitch.MidiNote::assume_valid(number),
        rate,
      )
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
