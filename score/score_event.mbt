///|
/// One event of a score: the note it plays and its controls (ADR-0022).
#derive(Eq, Debug)
pub(all) struct ScoreEvent {
  note : @sound.Note
  controls : @pattern.ControlMap
}

///|
/// An event that plays `note` with no controls set.
pub fn ScoreEvent::ScoreEvent(note : @sound.Note) -> ScoreEvent {
  { note, controls: @pattern.ControlMap::empty(), }
}

///|
pub impl @pattern.WithControls for ScoreEvent with fn controls(self) {
  self.controls
}

///|
pub impl @pattern.WithControls for ScoreEvent with fn with_controls(
  self,
  controls,
) {
  { ..self, controls: self.controls.merge(controls), }
}
