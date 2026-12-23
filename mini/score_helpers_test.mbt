///|
/// The pitch `event` plays, if it is a note.
fn pitch_of(event : @score.ScoreEvent) -> Double? {
  match event.sound {
    Note(instrument, ..) if !instrument.is_pitched() => None
    Note(_, pitch~) | Play(_, pitch~) => Some(pitch)
  }
}

///|
/// The name of the drum `event` hits, if it is a hit.
fn drum_of(event : @score.ScoreEvent) -> String? {
  match event.sound {
    Note(drum, ..) if !drum.is_pitched() => Some(drum.name())
    Note(_, ..) | Play(_, ..) => None
  }
}
