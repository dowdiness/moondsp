///|
/// The pitch `event` plays at.
fn pitch_of(event : @score.ScoreEvent) -> Double {
  event.note.pitch
}

///|
/// The name of the sound `event` plays.
fn name_of(event : @score.ScoreEvent) -> String {
  event.note.sound.name()
}
