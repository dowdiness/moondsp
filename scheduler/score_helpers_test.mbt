///|
fn drum_named(name : String) -> @score.Drum {
  @score.Drum::parse(name).unwrap()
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
      { sound: Note(@score.Instrument::default(), pitch~), controls: rest, }
    None => { sound: Hit(drum_named("bd")), controls: rest, }
  }
}

///|
/// The document form of `@score.note(pitch)`: one note atom filling each cycle.
fn note_doc(
  id : @identity.PatternNodeId,
  pitch : Double,
) -> @pattern.PatternDoc[@score.ScoreEvent] {
  let sound = @score.Sound::Note(@score.Instrument::default(), pitch~)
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
  drum : @score.Drum,
) -> @pattern.PatternDoc[@score.ScoreEvent] {
  let sound = @score.Sound::Hit(drum)
  @pattern.PatternDoc::atom(
    id~,
    value=@score.ScoreEvent(sound),
    content=sound.content(),
  )
}
