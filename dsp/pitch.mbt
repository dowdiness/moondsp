///|
/// 440 × 2^((n − 69) / 12) Hz for the notes n from 60 to 71, each the nearest
/// `Double`.
let middle_octave_hz : ReadOnlyArray[Double] = [
  261.6255653005986, 277.1826309768721, 293.6647679174076, 311.1269837220809, 329.6275569128699,
  349.2282314330039, 369.9944227116344, 391.99543598174927, 415.3046975799451, 440.0,
  466.1637615180899, 493.8833012561241,
]

///|
/// What takes a note of the octave from 60 to the same note of each octave
/// of MIDI notes, from 0 to 11 up to 120 to 127.
let octave_scale : ReadOnlyArray[Double] = [
  0.03125, 0.0625, 0.125, 0.25, 0.5, 1.0, 2.0, 4.0, 8.0, 16.0, 32.0,
]

///|
/// Past this many semitones from 0, a frequency is 0 or infinite.
const FARTHEST_FOLDED_PITCH : Double = 1.0e6

///|
/// The frequency of a MIDI pitch, with 69 at 440 Hz: that of the semitone at
/// or below it, raised by the rest. So a whole pitch has the same frequency
/// on every target, and an octave is exactly a factor of two.
pub fn midi_to_hz(pitch : Double) -> Double {
  guard pitch.abs() < FARTHEST_FOLDED_PITCH else {
    return 440.0 * @math.pow(2.0, (pitch - 69.0) / 12.0)
  }
  let semitone = pitch.floor()
  let octave = (semitone / 12.0).floor()
  let in_octave = (semitone - 12.0 * octave).to_int()
  let rest = @math.pow(2.0, (pitch - semitone) / 12.0)
  @math.scalbn(middle_octave_hz[in_octave] * rest, octave.to_int() - 5)
}

///|
pub fn hz_to_midi(hz : Double) -> Double {
  69.0 + 12.0 * @math.log2(hz / 440.0)
}

///|
/// `midi_to_hz` of a note, without its `pow`.
fn hz_of_note(note : @pitch.MidiNote) -> Double {
  middle_octave_hz[note.number % 12] * octave_scale[note.number / 12]
}

///|
/// The step of a note: of `midi_to_hz(note.number)` Hz, as `from_hz` gives
/// it. It allocates nothing and calls no `pow`, so a render can ask for the
/// step of a note that it has just chosen.
pub fn PhaseStep::from_midi(
  note : @pitch.MidiNote,
  sample_rate : SampleRate,
) -> PhaseStep {
  step_of_turns(hz_of_note(note) / sample_rate.hz)
}
