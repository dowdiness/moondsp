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
