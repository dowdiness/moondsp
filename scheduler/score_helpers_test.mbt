///|
fn drum_named(name : String) -> @sound.Drum {
  @sound.Drum::parse(name).unwrap()
}

///|
/// An event with `controls`: a note at their `Note` when they set one, else a
/// hit, which gives its voice no pitch.
fn played(controls : @pattern.ControlMap) -> @score.ScoreEvent {
  let rest = @pattern.ControlMap::empty()
  let mut rest = rest
  controls.each((key, value) => if key != Note { rest = rest.set(key, value) })
  match controls.get(Note) {
    Some(pitch) =>
      { sound: Note(@sound.Instrument::default(), pitch~), controls: rest, }
    None => { sound: Hit(drum_named("bd")), controls: rest, }
  }
}

///|
/// The document form of `@score.note(pitch)`: one note atom filling each cycle.
fn note_doc(
  id : @identity.PatternNodeId,
  pitch : Double,
) -> @pattern.PatternDoc[@score.ScoreEvent] {
  let sound = @sound.Sound::Note(@sound.Instrument::default(), pitch~)
  @pattern.PatternDoc::atom(
    id~,
    value=@score.ScoreEvent(sound),
    content=sound.content(),
  )
}

///|
/// The document form of `@score.hit(drum)`: one hit atom filling each cycle.
fn hit_doc(
  id : @identity.PatternNodeId,
  drum : @sound.Drum,
) -> @pattern.PatternDoc[@score.ScoreEvent] {
  let sound = @sound.Sound::Hit(drum)
  @pattern.PatternDoc::atom(
    id~,
    value=@score.ScoreEvent(sound),
    content=sound.content(),
  )
}
