///|
/// 440 × 2^((n − 69) / 12) Hz for the note n that is `in_octave` semitones,
/// 0 to 11, above the start of `octave`, where octave 5 starts at note 60.
/// The twelve of octave 5 are each the nearest `Double`, and another octave
/// is exactly a power of two away.
fn semitone_hz(in_octave : Int32, octave : Int32) -> Double {
  let middle = match in_octave {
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
    11 => 493.8833012561241
    _ => panic()
  }
  @math.scalbn(middle, octave - 5)
}

///|
/// A pitch this far from 0 has the frequency 0 or infinity, and so has any
/// pitch farther.
const FARTHEST_PITCH : Double = 1.0e6

///|
/// The frequency of a MIDI pitch, with 69 at 440 Hz: that of the semitone at
/// or below it, raised by the rest. So a whole pitch has the same frequency
/// on every target, and an octave is exactly a factor of two.
/// A pitch within rounding below a semitone can be one unit in the last
/// place above that semitone.
pub fn midi_to_hz(pitch : Double) -> Double {
  guard pitch == pitch else { return pitch }
  let pitch = pitch.clamp(min=-FARTHEST_PITCH, max=FARTHEST_PITCH)
  let semitone = pitch.floor()
  let octave = (semitone / 12.0).floor()
  let in_octave = (semitone - 12.0 * octave).to_int()
  semitone_hz(in_octave, octave.to_int()) *
  @math.pow(2.0, (pitch - semitone) / 12.0)
}

///|
pub fn hz_to_midi(hz : Double) -> Double {
  69.0 + 12.0 * @math.log2(hz / 440.0)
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
  let hz = semitone_hz(note.number % 12, note.number / 12)
  step_of_turns(hz / sample_rate.hz)
}
