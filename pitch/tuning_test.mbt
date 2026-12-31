///|
/// `bits` as a whole number from `low` to `high`.
fn whole_between(bits : Int32, low : Int32, high : Int32) -> Int32 {
  let span = high - low + 1
  low + (bits % span + span) % span
}

///|
test "prop: note 69 plus k octaves is exactly 440 Hz times 2^k" {
  @qc.quick_check_fn((bits : Int32) => {
    let octaves = whole_between(bits, -8, 8)
    let mut expected = 440.0
    for _ in 0..<octaves.abs() {
      expected = if octaves > 0 { expected * 2.0 } else { expected / 2.0 }
    }
    @pitch.midi_to_hz((69 + 12 * octaves).to_double()) == expected
  })
}

///|
test "prop: one semitone up multiplies the frequency by 2^(1/12)" {
  let semitone = 1.0594630943592953
  @qc.quick_check_fn(
    (input : (Int32, Int32)) => {
      let (bits, fraction) = input
      let pitch = whole_between(bits, -200, 300).to_double() +
        whole_between(fraction, 0, 999).to_double() / 1000.0
      let ratio = @pitch.midi_to_hz(pitch + 1.0) / @pitch.midi_to_hz(pitch)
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
      let pitch = whole_between(bits, -100, 250).to_double() +
        whole_between(fraction, 0, 999).to_double() / 1000.0
      let hz = whole_between(bits, 1, 40000).to_double() +
        whole_between(fraction, 0, 999).to_double() / 1000.0
      (@pitch.hz_to_midi(@pitch.midi_to_hz(pitch)) - pitch).abs() <= 1.0e-12 &&
      (@pitch.midi_to_hz(@pitch.hz_to_midi(hz)) - hz).abs() <= 1.0e-13 * hz
    },
    max_success=1000,
  )
}

///|
test "prop: twelve semitones up is exactly twice the frequency" {
  @qc.quick_check_fn(
    (input : (Int32, Int32)) => {
      let (bits, eighths) = input
      // Eighths of a semitone are exact, and so is the pitch twelve above.
      let pitch = whole_between(bits, -200, 300).to_double() +
        whole_between(eighths, 0, 7).to_double() / 8.0
      @pitch.midi_to_hz(pitch + 12.0) == 2.0 * @pitch.midi_to_hz(pitch)
    },
    max_success=1000,
  )
}

///|
test "midi_to_hz: a pitch too far has the limit of its frequency" {
  assert_eq(@pitch.midi_to_hz(1.0e300), @double.infinity)
  assert_eq(@pitch.midi_to_hz(@double.infinity), @double.infinity)
  assert_eq(@pitch.midi_to_hz(-1.0e300), 0.0)
  assert_eq(@pitch.midi_to_hz(@double.neg_infinity), 0.0)
  assert_true(@pitch.midi_to_hz(@double.not_a_number).is_nan())
}

///|
test "midi_to_hz: a whole pitch is the nearest Double to its frequency" {
  // 440 / √2 = 311.12698372208091…, and 440 × 2^(−9/12) = 261.62556530059863…
  assert_eq(@pitch.midi_to_hz(63.0), 311.1269837220809)
  assert_eq(@pitch.midi_to_hz(60.0), 261.6255653005986)
  assert_eq(@pitch.midi_to_hz(69.0), 440.0)
  assert_eq(@pitch.midi_to_hz(-3.0), 6.875)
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
    let bits = @pitch.midi_to_hz((60 + in_octave).to_double()).reinterpret_as_uint64()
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
test "midi_to_hz: the limits are reached before the farthest pitch" {
  assert_eq(@pitch.midi_to_hz(999999.5), @double.infinity)
  assert_eq(@pitch.midi_to_hz(-999999.5), 0.0)
}

///|
test "hz: every note has the frequency of its number" {
  for number in 0..<=127 {
    assert_eq(
      @pitch.MidiNote::assume_valid(number).hz(),
      @pitch.midi_to_hz(number.to_double()),
    )
  }
}
