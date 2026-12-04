///|
pub fn PatternScheduler::active_note_count(self : PatternScheduler) -> Int32 {
  self.active_notes.length()
}

///|
/// Notes refused at dispatch since the transport last reset, because an onset
/// value lies outside its domain or the sound routes to a pool this scheduler
/// does not play.
pub fn PatternScheduler::rejected_note_count(self : PatternScheduler) -> Int32 {
  self.rejected_notes
}
