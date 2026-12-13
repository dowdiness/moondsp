///|
pub fn midi_to_hz(pitch : Double) -> Double {
  440.0 * @math.pow(2.0, (pitch - 69.0) / 12.0)
}

///|
pub fn hz_to_midi(hz : Double) -> Double {
  69.0 + 12.0 * @math.log2(hz / 440.0)
}

///|
pub fn PhaseStep::from_midi(
  note : @pitch.MidiNote,
  sample_rate : SampleRate,
) -> PhaseStep {
  step_of_turns(midi_to_hz(note.number().to_double()) / sample_rate.hz())
}
