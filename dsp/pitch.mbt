///|
/// 440 × 2^((n − 69) / 12) Hz, as the nearest `Double`, for the note n that is
/// `in_octave` semitones, 0 to 11, above 60.
fn middle_octave_hz(in_octave : Int32) -> Double {
  match in_octave {
    0 => 261.6255653005986
    1 => 277.1826309768721
    2 => 293.6647679174076
    3 => 311.1269837220809
    4 => 329.6275569128699
    5 => 349.2282314330039
    6 => 369.9944227116344
    7 => 391.99543598174927
    8 => 415.3046975799451
    9 => 440.0
    10 => 466.1637615180899
    _ => 493.8833012561241
  }
}

///|
/// Past this many semitones from 0, a frequency is 0 or infinite.
const FARTHEST_FOLDED_PITCH : Double = 1.0e6

///|
/// The frequency of a MIDI pitch, with 69 at 440 Hz: that of the semitone at
/// or below it, raised by the rest. So a whole pitch has the same frequency
/// on every target, and an octave is exactly a factor of two.
/// A pitch within rounding below a semitone can be one unit in the last
/// place above that semitone.
pub fn midi_to_hz(pitch : Double) -> Double {
  guard pitch.abs() < FARTHEST_FOLDED_PITCH else {
    return 440.0 * @math.pow(2.0, (pitch - 69.0) / 12.0)
  }
  let semitone = pitch.floor()
  let octave = (semitone / 12.0).floor()
  let in_octave = (semitone - 12.0 * octave).to_int()
  let rest = @math.pow(2.0, (pitch - semitone) / 12.0)
  @math.scalbn(middle_octave_hz(in_octave) * rest, octave.to_int() - 5)
}

///|
pub fn hz_to_midi(hz : Double) -> Double {
  69.0 + 12.0 * @math.log2(hz / 440.0)
}

///|
/// `midi_to_hz` of a note, without its `pow`.
fn hz_of_note(note : @pitch.MidiNote) -> Double {
  @math.scalbn(middle_octave_hz(note.number % 12), note.number / 12 - 5)
}

///|
/// The step of a note: of `midi_to_hz(note.number)` Hz, as `from_hz` gives
/// it. It allocates nothing and calls no `pow`, so a render can ask for the
/// step of a note that it has just chosen.
///
/// ```mbt check
/// test {
///   let rate = @dsp.SampleRate(48000.0)
///   let a4 = @dsp.PhaseStep::from_midi(@pitch.MidiNote(69), rate)
///   assert_eq(a4, @dsp.PhaseStep::from_hz(440.0, rate))
///   // Seven cents sharp, for a second oscillator.
///   let sharp = a4.scale(@dsp.FrequencyRatio::from_cents(7.0))
///   assert_true(sharp > a4)
/// }
/// ```
pub fn PhaseStep::from_midi(
  note : @pitch.MidiNote,
  sample_rate : SampleRate,
) -> PhaseStep {
  step_of_turns(hz_of_note(note) / sample_rate.hz)
}
