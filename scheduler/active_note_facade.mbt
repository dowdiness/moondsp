///|
pub fn PatternScheduler::active_note_count(self : PatternScheduler) -> Int32 {
  let mut total = self.active_notes.length()
  if @read.current(self.compiled.run) is Some(_) || self.compiled.end is Some(_) {
    for slots in self.compiled.voices {
      for row in slots {
        if row.gated {
          total += 1
        }
      }
    }
  }
  total
}

///|
/// Notes refused at dispatch since the transport last reset, because an onset
/// value lies outside its domain or the sound routes to a pool this scheduler
/// does not play.
pub fn PatternScheduler::rejected_note_count(self : PatternScheduler) -> Int32 {
  self.rejected_notes
}
