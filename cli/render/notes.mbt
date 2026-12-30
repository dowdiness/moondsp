///|
/// A note as it was started.
priv struct PlayedNote {
  /// Its number among all notes of the performance.
  number : Int32
  /// `None` in a pattern.
  part_index : Int32?
  frame : Int32
  sound : String
  pitch : Double
  pan : Double
}

///|
/// The notes of each layer, in the order they start.
priv struct LayerNotes {
  spec : @plan.RenderSpec
  block : OnsetBlock
  mut count : Int32
  notes : FixedArray[Array[PlayedNote]]
}

///|
fn LayerNotes::LayerNotes(spec : @plan.RenderSpec) -> LayerNotes {
  {
    spec,
    block: OnsetBlock(),
    count: 0,
    notes: FixedArray::makei(spec.layers.length(), _ => []),
  }
}

///|
/// Take a note at a frame of the performance. Allocates nothing.
fn LayerNotes::record(
  self : LayerNotes,
  frame : Int32,
  onset : @player.Onset,
) -> Unit {
  guard frame < self.spec.window.onsets_until else { return }
  self.block.record(frame, onset)
}

///|
fn LayerNotes::end_block(self : LayerNotes) -> Unit raise RenderFailure {
  let { block, .. } = self
  block.drain(i => {
    let note = {
      number: self.count,
      part_index: block.part_indices[i],
      frame: block.frames[i],
      sound: block.sounds[i].name(),
      pitch: block.pitches[i],
      pan: block.playbacks[i].pan.get().unwrap_or(0.0),
    }
    self.count += 1
    let serials = block.serials(i)
    for layer, source in self.spec.layers {
      if source.encloses(outermost=block.outermost[i], depth=serials.length(), i => {
          serials[i]
        }) {
        self.notes[layer].push(note)
      }
    }
  })
}

///|
/// Notes that start this near to each other start at the same place. A part begins
/// at a fraction of a frame, which is another when the part has moved.
const SAME_PLACE : Int32 = 2

///|
/// Two pans that are nearer than this read the same.
const SAME_PAN : Double = 0.005

///|
/// What became of a note, with the new one before the old.
priv enum NoteChange {
  Kept(PlayedNote, PlayedNote)
  Replaced(PlayedNote, PlayedNote)
  Added(PlayedNote)
  Dropped(PlayedNote)
}

///|
/// The notes of a layer in both versions, place by place.
priv struct NoteChanges {
  /// Each with its place in the cycle, from 0 to 1.
  changes : Array[(NoteChange, Double)]
  /// The numbers of the notes that are not as they were, of each version.
  new : Set[Int32]
  old : Set[Int32]
  frames_per_cycle : Double
}

///|
fn NoteChanges::NoteChanges(tempo : @meter.Tempo) -> NoteChanges {
  {
    changes: [],
    new: Set([]),
    old: Set([]),
    frames_per_cycle: RATE.to_double() * 240.0 / tempo.bpm(),
  }
}

///|
/// Compare the notes of one stretch of the score. Both start with it at `cycle`, and
/// have their frames from its start.
fn NoteChanges::compare(
  self : NoteChanges,
  cycle : Double,
  new : Array[PlayedNote],
  old : Array[PlayedNote],
) -> Unit {
  let run = (notes : Array[PlayedNote], from : Int32, start : Int32) => {
    for i = from; i < notes.length(); i = i + 1 {
      guard notes[i].frame <= start + SAME_PLACE else { break i }
    } nobreak {
      i
    }
  }
  for i = 0, j = 0; i < new.length() || j < old.length(); {
    let start = match (new.get(i), old.get(j)) {
      (Some(a), Some(b)) => a.frame.min(b.frame)
      (Some(a), None) => a.frame
      (None, Some(b)) => b.frame
      (None, None) => break
    }
    let next_i = run(new, i, start)
    let next_j = run(old, j, start)
    let place = cycle + start.to_double() / self.frames_per_cycle
    self.compare_place(place - place.floor(), new[i:next_i], old[j:next_j])
    continue next_i, next_j
  }
}

///|
/// Compare the notes that start at one place. The same note is kept, and the others
/// are paired from the lowest up.
fn NoteChanges::compare_place(
  self : NoteChanges,
  place : Double,
  new : ArrayView[PlayedNote],
  old : ArrayView[PlayedNote],
) -> Unit {
  let old = old.to_owned()
  let others = []
  for note in new {
    match
      old.search_by(b => {
        b.sound == note.sound && (b.pitch - note.pitch).abs() < 0.005
      }) {
      Some(j) => self.changes.push((Kept(note, old.remove(j)), place))
      None => others.push(note)
    }
  }
  others.sort_by((a, b) => a.pitch.compare(b.pitch))
  old.sort_by((a, b) => a.pitch.compare(b.pitch))
  for note in others {
    self.new.insert(note.number)
  }
  for note in old {
    self.old.insert(note.number)
  }
  for i in 0..<others.length().max(old.length()) {
    let change = match (others.get(i), old.get(i)) {
      (Some(a), Some(b)) => Replaced(a, b)
      (Some(a), None) => Added(a)
      (None, Some(b)) => Dropped(b)
      (None, None) => break
    }
    self.changes.push((change, place))
  }
}

///|
/// Whether both have notes that are not as they were in common.
fn NoteChanges::shares(self : NoteChanges, other : NoteChanges) -> Bool {
  self.new.iter().any(note => other.new.contains(note)) ||
  self.old.iter().any(note => other.old.contains(note))
}

///|
/// Whether every note is as it was, and heard where it was.
fn NoteChanges::is_empty(self : NoteChanges) -> Bool {
  self.changes
  .iter()
  .all(change => change.0 is Kept(a, b) && (a.pan - b.pan).abs() < SAME_PAN)
}

///|
/// How many different changes of a layer's notes are told.
const TOLD_CHANGES : Int32 = 4

///|
/// What to say of the changes, the most frequent first.
fn NoteChanges::to_facts(self : NoteChanges) -> Array[String] {
  let facts = []
  let count = (of : (NoteChange) -> Bool) => {
    self.changes.iter().filter(c => of(c.0)).count()
  }
  let added = count(c => c is Added(_))
  let dropped = count(c => c is Dropped(_))
  let replaced = count(c => c is Replaced(_))
  let new = count(c => !(c is Dropped(_)))
  if added != dropped {
    facts.push("\{notes_text(new)}, was \{new - added + dropped}")
  }
  if self.interval() is Some(semitones) {
    let direction = if semitones > 0.0 { "higher" } else { "lower" }
    let which = if replaced == new && added == 0 {
      "every note"
    } else {
      "\{replaced} of its \{notes_text(new)}"
    }
    let size = plain(semitones.abs())
    let unit = if size == "1" { "semitone" } else { "semitones" }
    facts.push("\{which} \{size} \{unit} \{direction}")
  } else {
    let by_pitch = self.has_tune()
    let kinds : Map[String, Array[Double]] = Map([])
    for change in self.changes {
      let text = match change.0 {
        Kept(_) => continue
        Replaced(a, b) => {
          let (sounds, pitches) = (a.sound != b.sound, a.pitch != b.pitch)
          let name = (note : PlayedNote) => {
            if !by_pitch || (sounds && !pitches) {
              note.sound
            } else if sounds {
              "\{note.pitch_text()} on \{note.sound}"
            } else {
              note.pitch_text()
            }
          }
          "\{name(a)} instead of \{name(b)}"
        }
        Added(note) => "also \{note.name(by_pitch~)}"
        Dropped(note) => "no \{note.name(by_pitch~)}"
      }
      kinds.get_or_init(text, () => []).push(change.1)
    }
    let kinds = kinds.to_array()
    kinds
    .mut_view()
    .stable_sort_by((a, b) => b.1.length().compare(a.1.length()))
    for kind in kinds[:TOLD_CHANGES.min(kinds.length())] {
      let (text, places) = kind
      let place = if places.length() == self.changes.length() {
        if places.length() == 1 {
          ""
        } else {
          " in every note"
        }
      } else {
        self.places_text(places)
      }
      facts.push("\{text}\{place}")
    }
    if kinds.length() > TOLD_CHANGES {
      let more = kinds[TOLD_CHANGES:]
        .iter()
        .fold(init=0, (sum, kind) => sum + kind.1.length())
      facts.push("\{notes_text(more)} changed in other ways")
    }
  }
  if self.pan_text() is Some(text) {
    facts.push(text)
  }
  facts
}

///|
/// The interval by which more than one note moved, if there is no other change.
fn NoteChanges::interval(self : NoteChanges) -> Double? {
  let mut interval = None
  let pitches = Set([])
  for change in self.changes {
    match change.0 {
      Kept(_) => ()
      Replaced(a, b) if a.sound == b.sound => {
        let moved = a.pitch - b.pitch
        if interval is Some(other) && (moved - other).abs() >= 0.005 {
          return None
        }
        interval = Some(moved)
        pitches.insert(b.pitch)
      }
      _ => return None
    }
  }
  if pitches.length() > 1 {
    interval
  } else {
    None
  }
}

///|
/// Whether a sound is played at more than one pitch.
fn NoteChanges::has_tune(self : NoteChanges) -> Bool {
  let pitches : Map[String, Double] = Map([])
  let is_other = (note : PlayedNote) => {
    pitches.get_or_init(note.sound, () => note.pitch) != note.pitch
  }
  self.changes
  .iter()
  .any(change => {
    match change.0 {
      Kept(a, b) | Replaced(a, b) => is_other(a) || is_other(b)
      Added(note) | Dropped(note) => is_other(note)
    }
  })
}

///|
fn PlayedNote::pitch_text(self : PlayedNote) -> String {
  @pitch.note_name(self.pitch).unwrap_or("pitch \{plain(self.pitch)}")
}

///|
fn PlayedNote::name(self : PlayedNote, by_pitch~ : Bool) -> String {
  if by_pitch {
    self.pitch_text()
  } else {
    self.sound
  }
}

///|
/// Where notes start in the cycle, unless there are too many places to read.
fn NoteChanges::places_text(
  self : NoteChanges,
  places : Array[Double],
) -> String {
  let near = SAME_PLACE.to_double() / self.frames_per_cycle
  let texts = []
  let sorted = places.copy()
  sorted.sort()
  for place in sorted {
    let text = fraction_text(place, near~)
    if !texts.contains(text) {
      texts.push(text)
    }
  }
  if texts.length() <= 4 {
    " at \{listed(texts)}"
  } else {
    " (\{notes_text(places.length())})"
  }
}

///|
/// The simplest fraction within `near` of a place in the cycle.
fn fraction_text(place : Double, near~ : Double) -> String {
  for d in 1..<=64 {
    let n = (place * d.to_double()).round()
    if (n / d.to_double() - place).abs() <= near {
      return if d == 1 { "0" } else { "\{n.to_int()}/\{d}" }
    }
  }
  fixed(place, 3)
}

///|
/// Where the notes are heard between left and right, if a note that was there moved.
fn NoteChanges::pan_text(self : NoteChanges) -> String? {
  let mut has_moved = false
  let new = []
  let old = []
  for change in self.changes {
    match change.0 {
      Kept(a, b) | Replaced(a, b) => {
        has_moved = has_moved || (a.pan - b.pan).abs() >= SAME_PAN
        new.push(a.pan)
        old.push(b.pan)
      }
      Added(a) => new.push(a.pan)
      Dropped(b) => old.push(b.pan)
    }
  }
  guard has_moved else { return None }
  let range = (pans : Array[Double]) => {
    let least = pans.iter().minimum().unwrap()
    let most = pans.iter().maximum().unwrap()
    if most - least < SAME_PAN {
      plain(most)
    } else {
      "from \{plain(least)} to \{plain(most)}"
    }
  }
  let now = range(new)
  let before = range(old)
  Some(
    if now == before {
      "other notes left and right, from pan \{now}"
    } else {
      "pan \{now}, was \{before}"
    },
  )
}

///|
fn notes_text(count : Int32) -> String {
  if count == 1 {
    "1 note"
  } else {
    "\{count} notes"
  }
}

///|
/// With two decimals at most, and no more than it needs.
fn plain(value : Double) -> String {
  let text = fixed(value, 2)
  text.trim_end(chars="0").trim_end(chars=".").to_owned()
}

///|
/// As in `a, b and c`.
fn listed(items : Array[String]) -> String {
  match items {
    [] => ""
    [only] => only
    [.. first, last] => "\{first.join(", ")} and \{last}"
  }
}
