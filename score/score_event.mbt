///|
/// One event of a score: the sound it plays and its controls (ADR-0022).
#derive(Eq, Debug)
pub(all) struct ScoreEvent {
  sound : @sound.Sound
  controls : @pattern.ControlMap
}

///|
pub extend ScoreEvent with Eq::{not_equal, equal}

///|
pub extend ScoreEvent with Debug::{to_repr}

///|
/// An event that plays `sound` with no controls set.
pub fn ScoreEvent::ScoreEvent(sound : @sound.Sound) -> ScoreEvent {
  { sound, controls: @pattern.ControlMap::empty(), }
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
