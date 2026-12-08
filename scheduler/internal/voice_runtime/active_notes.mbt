///|
/// Scheduler-owned active voice with its performance-sample gate-off time.
priv struct ActiveNote {
  mut instrument : Int32
  mut handle : @voice.VoiceHandle
  mut origin : @model.VoiceOrigin
  mut end_sample : Int64
  mut musical_end : @transport.Reachable?
}

///|
fn ActiveNote::ActiveNote(
  instrument~ : Int32,
  handle~ : @voice.VoiceHandle,
  origin~ : @model.VoiceOrigin,
  end_sample~ : Int64,
  musical_end~ : @transport.Reachable?,
) -> ActiveNote {
  { instrument, handle, origin, end_sample, musical_end, }
}

///|
fn ActiveNote::assign(
  self : ActiveNote,
  instrument~ : Int32,
  handle~ : @voice.VoiceHandle,
  origin~ : @model.VoiceOrigin,
  end_sample~ : Int64,
  musical_end~ : @transport.Reachable?,
) -> Unit {
  self.instrument = instrument
  self.handle = handle
  self.origin = origin
  self.end_sample = end_sample
  self.musical_end = musical_end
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
/// Reuses `ActiveNote` slots across note-on/note-off cycles so steady-state
/// rendering allocates no per-onset note records.
pub struct ActiveNotes {
  priv notes : Array[ActiveNote]
  priv mut len : Int32
}

///|
pub fn ActiveNotes::ActiveNotes() -> ActiveNotes {
  { notes: [], len: 0, }
}

///|
pub fn ActiveNotes::length(self : ActiveNotes) -> Int32 {
  self.len
}

///|
pub fn ActiveNotes::push_note(
  self : ActiveNotes,
  instrument~ : Int32,
  handle~ : @voice.VoiceHandle,
  origin~ : @model.VoiceOrigin,
  end_sample~ : Int64,
  musical_end? : @transport.Reachable,
) -> Unit {
  // A stolen voice's old endpoint must not retain another record for its slot.
  for i in 0..<self.len {
    let existing = self.notes[i]
    if existing.instrument == instrument &&
      existing.handle.slot() == handle.slot() {
      existing.assign(instrument~, handle~, origin~, end_sample~, musical_end~)
      return
    }
  }
  if self.len < self.notes.length() {
    self.notes[self.len].assign(
      instrument~,
      handle~,
      origin~,
      end_sample~,
      musical_end~,
    )
  } else {
    self.notes.push(
      ActiveNote(instrument~, handle~, origin~, end_sample~, musical_end~),
    )
  }
  self.len += 1
}

///|
pub fn ActiveNotes::clear(self : ActiveNotes) -> Unit {
  self.len = 0
}

///|
pub fn ActiveNotes::kill_all(
  self : ActiveNotes,
  pools : Array[@voice.VoicePool],
) -> Unit {
  for i in 0..<self.len {
    self.notes[i].kill(pools)
  }
}

///|
fn ActiveNotes::swap_remove_at(self : ActiveNotes, index : Int32) -> Unit {
  let last = self.len - 1
  if index < last {
    let removed = self.notes[index]
    self.notes[index] = self.notes[last]
    self.notes[last] = removed
  }
  self.len = last
}

///|
pub fn ActiveNotes::expire_at_sample(
  self : ActiveNotes,
  pools : Array[@voice.VoicePool],
  sample : Int64,
) -> Unit {
  let mut i = 0
  while i < self.len {
    if self.notes[i].expires_at(sample) {
      self.notes[i].note_off(pools)
      // WHY swap-remove: Array::remove shifts all later elements O(n).
      // Swap with last + decrement len is O(1) and keeps the record for reuse.
      self.swap_remove_at(i)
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
  let mut total = 0
  for i in 0..<self.len {
    if matches(self.notes[i].origin()) {
      total += 1
    }
  }
  total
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
  while i < self.len {
    if matches(self.notes[i].origin()) {
      if kill {
        self.notes[i].kill(pools)
      } else {
        self.notes[i].note_off(pools)
      }
      self.swap_remove_at(i)
      count += 1
    } else {
      i += 1
    }
  }
  count
}

///|
/// Remove voices whose origin matches `scope`, without allocating a matcher
/// closure.
pub fn[S : @model.VoiceScope] ActiveNotes::remove_matching_scope(
  self : ActiveNotes,
  scope : S,
  pools : Array[@voice.VoicePool],
  kill~ : Bool,
) -> Int32 {
  let mut count = 0
  let mut i = 0
  while i < self.len {
    if scope.matches(self.notes[i].origin()) {
      if kill {
        self.notes[i].kill(pools)
      } else {
        self.notes[i].note_off(pools)
      }
      self.swap_remove_at(i)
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
  for i in 0..<self.len {
    let note = self.notes[i]
    if note.instrument == instrument &&
      matches(note.origin()) &&
      selection.push(note.handle()) is Some(error) {
      return Some(error)
    }
  }
  None
}

///|
/// Choose the voices of `instrument` matching `scope` in `selection`, without
/// allocating a matcher closure.
pub fn[S : @model.VoiceScope] ActiveNotes::select_voices_scope(
  self : ActiveNotes,
  scope : S,
  instrument : Int32,
  selection : @voice.VoiceSelection,
) -> @voice.VoiceControlError? {
  for i in 0..<self.len {
    let note = self.notes[i]
    if note.instrument == instrument &&
      scope.matches(note.origin()) &&
      selection.push(note.handle()) is Some(error) {
      return Some(error)
    }
  }
  None
}

///|
pub fn ActiveNotes::next_end_sample(self : ActiveNotes, limit : Int64) -> Int64 {
  let mut next = limit
  for i in 0..<self.len {
    let end_sample = self.notes[i].end_sample
    if end_sample < next {
      next = end_sample
    }
  }
  next
}

///|
pub fn ActiveNotes::retime(
  self : ActiveNotes,
  convert : (@transport.Reachable) -> Int64,
) -> Unit {
  for i in 0..<self.len {
    let note = self.notes[i]
    if note.musical_end is Some(end_) {
      note.end_sample = convert(end_)
    }
  }
}
