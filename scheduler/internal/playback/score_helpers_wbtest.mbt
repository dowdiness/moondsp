///|
/// The pitch `event` plays, if it is a note.
fn pitch_of(event : @score.ScoreEvent) -> Double? {
  match event.sound {
    Note(_, pitch~) | Play(_, pitch~) => Some(pitch)
    Hit(_) => None
  }
}

///|
/// The document form of `@score.note(pitch)`, addressed by node `name`.
fn note_doc(
  name : String,
  pitch : Double,
) -> @pattern.PatternDoc[@score.ScoreEvent] raise {
  let sound = @score.Sound::Note(@score.Instrument::default(), pitch~)
  @pattern.PatternDoc::atom(
    id=@identity.PatternNodeId::from_string(name),
    value=@score.ScoreEvent(sound),
    content=sound.content(),
  )
}
