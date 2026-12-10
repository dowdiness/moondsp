///|
/// Scheduler-owned active voice with its performance-sample gate-off time.

///|
/// A validated gate ratio strictly inside `(0.0, 1.0)`.
#valtype
#derive(Eq, Compare, Debug)
pub struct OpenUnitRatio {
  priv value : Double
}

///|
pub fn OpenUnitRatio::from_double(value : Double) -> OpenUnitRatio? {
  if value > 0.0 && value < 1.0 {
    Some({ value, })
  } else {
    None
  }
}

///|
pub fn OpenUnitRatio::value(self : OpenUnitRatio) -> Double {
  self.value
}

///|
let default_open_ratio : OpenUnitRatio = { value: 0.5, }

///|
/// Scale an event's sample interval `[start, raw_end)` by a validated open-unit
/// gate ratio in `(0, 1)`, keeping `end_sample` within `[start, raw_end]`.
pub fn scaled_gate_end(
  start : Int64,
  raw_end : Int64,
  ratio : OpenUnitRatio,
) -> Int64 {
  let duration = raw_end - start
  if duration <= 0L {
    return start
  }
  let scaled = (duration.to_double() * ratio.value()).round().to_int64()
  let clamped = if scaled < 0L {
    0L
  } else if scaled > duration {
    duration
  } else {
    scaled
  }
  start + clamped
}

///|
/// Unboxed release-schedule tag stored inside `NoteRelease` and `ActiveNote`
/// so steady-state note-on allocates no per-onset enum payload on the heap.
#derive(Eq, Debug)
pub enum ReleaseKind {
  Fixed
  MusicalEnd
  Scaled
}

///|
/// Flat value-type release schedule shared between `PatternScheduler` release
/// resolution and `ActiveNotes`.
///
/// Field invariants enforced by constructors:
/// - `Fixed`: `musical_begin == None`, `musical_end == None`
/// - `MusicalEnd`: `musical_begin == None`, `musical_end == Some(_)`
/// - `Scaled`: `musical_begin == Some(_)`, `musical_end == Some(_)`, valid `gate_ratio`
#valtype
pub struct NoteRelease {
  priv kind : ReleaseKind
  priv end_sample : Int64
  priv musical_begin : @transport.Reachable?
  priv musical_end : @transport.Reachable?
  priv gate_ratio : OpenUnitRatio
}

///|
pub fn NoteRelease::fixed(end_sample : Int64) -> NoteRelease {
  {
    kind: Fixed,
    end_sample,
    musical_begin: None,
    musical_end: None,
    gate_ratio: default_open_ratio,
  }
}

///|
pub fn NoteRelease::musical(
  end_sample : Int64,
  musical_end : @transport.Reachable,
) -> NoteRelease {
  {
    kind: MusicalEnd,
    end_sample,
    musical_begin: None,
    musical_end: Some(musical_end),
    gate_ratio: default_open_ratio,
  }
}

///|
pub fn NoteRelease::scaled(
  end_sample : Int64,
  musical_begin : @transport.Reachable,
  musical_end : @transport.Reachable,
  gate_ratio : OpenUnitRatio,
) -> NoteRelease {
  {
    kind: Scaled,
    end_sample,
    musical_begin: Some(musical_begin),
    musical_end: Some(musical_end),
    gate_ratio,
  }
}

///|
pub fn NoteRelease::kind(self : NoteRelease) -> ReleaseKind {
  self.kind
}

///|
pub fn NoteRelease::end_sample(self : NoteRelease) -> Int64 {
  self.end_sample
}

///|
pub fn NoteRelease::musical_begin(self : NoteRelease) -> @transport.Reachable? {
  self.musical_begin
}

///|
pub fn NoteRelease::musical_end(self : NoteRelease) -> @transport.Reachable? {
  self.musical_end
}

///|
pub fn NoteRelease::gate_ratio(self : NoteRelease) -> OpenUnitRatio {
  self.gate_ratio
}

///|
priv struct ActiveNote {
  mut instrument : Int32
  mut handle : @voice.VoiceHandle
  mut origin : @model.VoiceOrigin
  mut release : NoteRelease
}

///|
fn ActiveNote::ActiveNote(
  instrument~ : Int32,
  handle~ : @voice.VoiceHandle,
  origin~ : @model.VoiceOrigin,
  release~ : NoteRelease,
) -> ActiveNote {
  { instrument, handle, origin, release, }
}

///|
fn ActiveNote::assign(
  self : ActiveNote,
  instrument~ : Int32,
  handle~ : @voice.VoiceHandle,
  origin~ : @model.VoiceOrigin,
  release~ : NoteRelease,
) -> Unit {
  self.instrument = instrument
  self.handle = handle
  self.origin = origin
  self.release = release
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
  self.release.end_sample <= sample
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
  ignore(pools[self.instrument].silence_voice(self.handle))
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
/// Record an active note with a validated release schedule.
/// Reuses an existing slot on voice steal or from previously expired notes.
pub fn ActiveNotes::push_note(
  self : ActiveNotes,
  instrument~ : Int32,
  handle~ : @voice.VoiceHandle,
  origin~ : @model.VoiceOrigin,
  release~ : NoteRelease,
) -> Unit {
  // A stolen voice's old endpoint must not retain another record for its slot.
  for i in 0..<self.len {
    let existing = self.notes[i]
    if existing.instrument == instrument &&
      existing.handle.slot() == handle.slot() {
      existing.assign(instrument~, handle~, origin~, release~)
      return
    }
  }
  if self.len < self.notes.length() {
    self.notes[self.len].assign(instrument~, handle~, origin~, release~)
  } else {
    self.notes.push(ActiveNote(instrument~, handle~, origin~, release~))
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
) -> @voice.VoiceStatus {
  for i in 0..<self.len {
    let note = self.notes[i]
    if note.instrument == instrument && matches(note.origin()) {
      let status = selection.push(note.handle())
      guard status is Applied else { return status }
    }
  }
  Applied
}

///|
/// Choose the voices of `instrument` matching `scope` in `selection`, without
/// allocating a matcher closure.
pub fn[S : @model.VoiceScope] ActiveNotes::select_voices_scope(
  self : ActiveNotes,
  scope : S,
  instrument : Int32,
  selection : @voice.VoiceSelection,
) -> @voice.VoiceStatus {
  for i in 0..<self.len {
    let note = self.notes[i]
    if note.instrument == instrument && scope.matches(note.origin()) {
      let status = selection.push(note.handle())
      guard status is Applied else { return status }
    }
  }
  Applied
}

///|
pub fn ActiveNotes::next_end_sample(self : ActiveNotes, limit : Int64) -> Int64 {
  let mut next = limit
  for i in 0..<self.len {
    let end_sample = self.notes[i].release.end_sample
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
    match note.release.kind {
      Fixed => ()
      MusicalEnd =>
        if note.release.musical_end is Some(end_) {
          note.release = NoteRelease::musical(convert(end_), end_)
        }
      Scaled =>
        if note.release.musical_begin is Some(begin) &&
          note.release.musical_end is Some(end_) {
          note.release = NoteRelease::scaled(
            scaled_gate_end(
              convert(begin),
              convert(end_),
              note.release.gate_ratio,
            ),
            begin,
            end_,
            note.release.gate_ratio,
          )
        }
    }
  }
}
