///|
/// Scheduler-owned active voice with its performance-sample gate-off time.
priv struct ActiveNote {
  instrument : Int32
  handle : @voice.VoiceHandle
  origin : @model.VoiceOrigin
  mut end_sample : Int64
  musical_end : @pattern.Rational?
}

///|
fn ActiveNote::ActiveNote(
  instrument~ : Int32,
  handle~ : @voice.VoiceHandle,
  origin~ : @model.VoiceOrigin,
  end_sample~ : Int64,
  musical_end~ : @pattern.Rational?,
) -> ActiveNote {
  { instrument, handle, origin, end_sample, musical_end, }
}

///|
fn ActiveNote::handle(self : ActiveNote) -> @voice.VoiceHandle {
  self.handle
}

///|
fn ActiveNote::origin(self : ActiveNote) -> @model.VoiceOrigin {
  self.origin
}

///|
fn ActiveNote::expires_at(self : ActiveNote, sample : Int64) -> Bool {
  self.end_sample <= sample
}

///|
fn ActiveNote::note_off(
  self : ActiveNote,
  pools : Array[@voice.VoicePool],
) -> Unit {
  ignore(pools[self.instrument].note_off(self.handle))
}

///|
fn ActiveNote::kill(self : ActiveNote, pools : Array[@voice.VoicePool]) -> Unit {
  ignore(pools[self.instrument].kill(self.handle))
}

///|
/// Scheduler-owned collection of active voice records.
pub struct ActiveNotes {
  priv notes : Array[ActiveNote]
}

///|
pub fn ActiveNotes::ActiveNotes() -> ActiveNotes {
  { notes: [], }
}

///|
pub fn ActiveNotes::length(self : ActiveNotes) -> Int32 {
  self.notes.length()
}

///|
pub fn ActiveNotes::push_note(
  self : ActiveNotes,
  instrument~ : Int32,
  handle~ : @voice.VoiceHandle,
  origin~ : @model.VoiceOrigin,
  end_sample~ : Int64,
  musical_end? : @pattern.Rational,
) -> Unit {
  // A stolen voice's old endpoint must not retain another record for its slot.
  for i in 0..<self.notes.length() {
    if self.notes[i].instrument == instrument &&
      self.notes[i].handle.slot() == handle.slot() {
      self.notes[i] = ActiveNote(
        instrument~,
        handle~,
        origin~,
        end_sample~,
        musical_end~,
      )
      return
    }
  }
  self.notes.push(
    ActiveNote(instrument~, handle~, origin~, end_sample~, musical_end~),
  )
}

///|
pub fn ActiveNotes::clear(self : ActiveNotes) -> Unit {
  self.notes.clear()
}

///|
pub fn ActiveNotes::kill_all(
  self : ActiveNotes,
  pools : Array[@voice.VoicePool],
) -> Unit {
  for note in self.notes {
    note.kill(pools)
  }
}

///|
pub fn ActiveNotes::expire_at_sample(
  self : ActiveNotes,
  pools : Array[@voice.VoicePool],
  sample : Int64,
) -> Unit {
  let mut i = 0
  while i < self.notes.length() {
    if self.notes[i].expires_at(sample) {
      self.notes[i].note_off(pools)
      // WHY swap-remove: Array::remove shifts all later elements O(n).
      // Swap with last + pop is O(1). Active-note order is not observable;
      // gate-off correctness depends only on end_sample, not position.
      let last = self.notes.length() - 1
      if i < last {
        self.notes[i] = self.notes[last]
      }
      ignore(self.notes.pop())
    } else {
      i = i + 1
    }
  }
}

///|
pub fn ActiveNotes::matching_count(
  self : ActiveNotes,
  matches : (@model.VoiceOrigin) -> Bool,
) -> Int32 {
  for note in self.notes; total = 0 {
    continue total + (if matches(note.origin()) { 1 } else { 0 })
  } nobreak {
    total
  }
}

///|
pub fn ActiveNotes::remove_matching(
  self : ActiveNotes,
  matches : (@model.VoiceOrigin) -> Bool,
  pools : Array[@voice.VoicePool],
  kill~ : Bool,
) -> Int32 {
  let mut count = 0
  let mut i = 0
  while i < self.notes.length() {
    if matches(self.notes[i].origin()) {
      if kill {
        self.notes[i].kill(pools)
      } else {
        self.notes[i].note_off(pools)
      }
      let last = self.notes.length() - 1
      if i < last {
        self.notes[i] = self.notes[last]
      }
      ignore(self.notes.pop())
      count += 1
    } else {
      i += 1
    }
  }
  count
}

///|
/// Choose the matching voices of `instrument` in `selection`, a selection of
/// that instrument's pool; `None` when each sounds, otherwise why not.
/// Allocates nothing.
pub fn ActiveNotes::select_voices(
  self : ActiveNotes,
  matches : (@model.VoiceOrigin) -> Bool,
  instrument : Int32,
  selection : @voice.VoiceSelection,
) -> @voice.VoiceControlError? {
  for note in self.notes {
    if note.instrument == instrument &&
      matches(note.origin()) &&
      selection.push(note.handle()) is Some(error) {
      return Some(error)
    }
  }
  None
}

///|
pub fn ActiveNotes::next_end_sample(self : ActiveNotes, limit : Int64) -> Int64 {
  for note in self.notes; next = limit {
    continue if note.end_sample < next { note.end_sample } else { next }
  } nobreak {
    next
  }
}

///|
/// Compute every musical endpoint against a proposed clock without mutating
/// the retained physical deadlines.
pub fn[E] ActiveNotes::compute_retime(
  self : ActiveNotes,
  convert : (@pattern.Rational) -> Result[Int64, E],
) -> Result[Array[Int64?], E] {
  let deadlines : Array[Int64?] = []
  for note in self.notes {
    match note.musical_end {
      None => deadlines.push(None)
      Some(end_) =>
        match convert(end_) {
          Err(e) => return Err(e)
          Ok(sample) => deadlines.push(Some(sample))
        }
    }
  }
  Ok(deadlines)
}

///|
/// Apply a previously computed endpoint plan. This method intentionally does
/// no conversion or validation; callers must preflight every scheduler first.
pub fn ActiveNotes::apply_retime(
  self : ActiveNotes,
  deadlines : Array[Int64?],
) -> Unit {
  for i in 0..<self.notes.length() {
    match deadlines[i] {
      None => ()
      Some(sample) => self.notes[i].end_sample = sample
    }
  }
}

///|
/// Recompute and apply all musical endpoints.
pub fn[E] ActiveNotes::retime(
  self : ActiveNotes,
  convert : (@pattern.Rational) -> Result[Int64, E],
) -> Result[Unit, E] {
  let deadlines = match self.compute_retime(convert) {
    Err(e) => return Err(e)
    Ok(deadlines) => deadlines
  }
  self.apply_retime(deadlines)
  Ok(())
}
