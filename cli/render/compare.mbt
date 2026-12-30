///|
/// Two versions of a score, to be played at the same time.
///
/// The old one is played at the tempo of the new, and a pattern for as many cycles, so
/// that what is left of a difference is not where it is heard.
pub struct Comparison {
  new : Job
  old : Job
  /// The tempo that the old version was written in, if it is another.
  priv old_tempo : @meter.Tempo?
  /// What the old version plays when it is played alone.
  priv old_extent : Extent
  priv stretches : Array[Stretch]
  priv pairs : Array[LayerPair]
}

///|
/// What both versions have: all they play, or a part of each, by its place among the parts
/// that are played.
priv enum Stretch {
  Whole
  Part(new~ : Int32, old~ : Int32)
}

///|
/// Its part in the new version, if it is one.
fn Stretch::in_new(self : Stretch) -> Int32? {
  match self {
    Whole => None
    Part(new~, ..) => Some(new)
  }
}

///|
fn Stretch::in_old(self : Stretch) -> Int32? {
  match self {
    Whole => None
    Part(old~, ..) => Some(old)
  }
}

///|
/// The frames of a part, or of all that is played.
fn @plan.RenderSpec::frames_of(
  self : @plan.RenderSpec,
  part : Int32?,
) -> (Int32, Int32) {
  match part {
    None => (0, self.window.onsets_until)
    Some(i) => (self.parts[i].start, self.parts[i].end)
  }
}

///|
/// Whether it is played at the same time in both, so that the sounds can be
/// subtracted. A part that starts elsewhere starts at another fraction of a frame.
fn Comparison::is_aligned(self : Comparison, stretch : Stretch) -> Bool {
  self.new.spec.frames_of(stretch.in_new()) ==
  self.old.spec.frames_of(stretch.in_old())
}

///|
/// Whether nothing moved: both have the same parts at the same time and end together. So
/// what rings between and after them can be compared too.
fn Comparison::is_parallel(self : Comparison) -> Bool {
  let { new, old, stretches, .. } = self
  new.spec.window.onsets_until == old.spec.window.onsets_until &&
  new.spec.parts.length() == old.spec.parts.length() &&
  stretches.length() == new.spec.parts.length().max(1) &&
  stretches.iter().all(stretch => self.is_aligned(stretch))
}

///|
/// Where two sounds are heard together.
priv enum Place {
  /// In a stretch that is at the same time in both.
  In(Int32)
  /// Between or after such stretches, where nothing moved.
  Elsewhere
  /// Where something moved, so that they cannot be subtracted.
  Moved
}

///|
/// Every frame that is played, with its places. Parts can overlap.
fn Comparison::places(self : Comparison) -> Array[(Int32, Int32, Place)] {
  let places = []
  for s, stretch in self.stretches {
    if self.is_aligned(stretch) {
      let (start, end) = self.new.spec.frames_of(stretch.in_new())
      places.push((start, end, In(s)))
    }
  }
  places.sort_by((a, b) => a.0.compare(b.0))
  let between = if self.is_parallel() { Elsewhere } else { Moved }
  let end = self.new.spec.window.frames.max(self.old.spec.window.frames)
  let gaps = []
  let from = for place in places; from = 0 {
    if place.0 > from {
      gaps.push((from, place.0, between))
    }
    continue from.max(place.1)
  } nobreak {
    from
  }
  gaps.push((from, end, between))
  [..places, ..gaps]
}

///|
/// Prepare to say what changed from `old` to this score.
pub fn Job::compare(
  self : Job,
  old : @check.AcceptedScore,
) -> Comparison raise RenderFailure {
  guard self.is_pattern() == (old.cue.score().kind() is Pattern) else {
    raise SongAndPattern
  }
  let tempo = self.spec.tempo
  let written = old.cue.score().tempo
  let old = if written == tempo {
    old
  } else {
    old.with_tempo(tempo) catch {
      error => raise OldTempo(tempo, error)
    }
  }
  let job = Job(old, range?=self.spec.range) catch { error => raise Old(error) }
  let old_extent = job.spec.extent
  let job = if self.spec.range is None &&
    self.is_pattern() &&
    old_extent.cycles() != self.spec.extent.cycles() {
    Job::planned(old, extent=self.spec.extent) catch {
      error => raise Old(error)
    }
  } else {
    job
  }
  if self.spec.range is Some(_) {
    guard self.spec.holds_parts_of(job.spec) else {
      raise OtherParts(parts_of(self.spec), parts_of(job.spec))
    }
  }
  {
    new: self,
    old: job,
    old_tempo: if written == tempo {
      None
    } else {
      Some(written)
    },
    old_extent,
    stretches: stretches(self, job),
    pairs: pair_layers(self.spec.layers, job.spec.layers),
  }
}

///|
fn Job::is_pattern(self : Job) -> Bool {
  self.accepted.cue.score().kind() is Pattern
}

///|
/// Whether both play the same cycles of the same parts, or all of them.
fn @plan.RenderSpec::holds_parts_of(
  self : @plan.RenderSpec,
  other : @plan.RenderSpec,
) -> Bool {
  self.parts.length() == other.parts.length() &&
  self.parts
  .iter()
  .zip(other.parts.iter())
  .all(pair => {
    let (a, b) = pair
    a.part.id == b.part.id &&
    ((a.is_whole() && b.is_whole()) || a.own_cycles() == b.own_cycles())
  })
}

///|
/// The cycles that are played, from the start of the part.
fn @plan.PartRun::own_cycles(self : @plan.PartRun) -> @time.Span {
  let { start, .. } = self.part.span
  @time.Span(self.cycles.start - start, self.cycles.end - start)
}

///|
fn parts_of(spec : @plan.RenderSpec) -> String {
  if spec.parts.is_empty() {
    return "no part"
  }
  some_of(
    spec.parts.map(run => {
      let name = part_text(run.part.name, run.part.id)
      if run.is_whole() {
        name
      } else {
        let { start, end, } = run.own_cycles()
        "cycles \{start}..\{end} of \{name}"
      }
    }),
  )
}

///|
fn stretches(new : Job, old : Job) -> Array[Stretch] {
  if new.is_pattern() {
    return [Whole]
  }
  [
    for i, run in new.spec.parts if old.spec.parts.search_by(other => {
      other.part.id == run.part.id
    })
    is Some(j) => Part(new=i, old=j)
  ]
}

///|
/// What two signals of the same length have in common, added up.
#valtype
priv struct Overlap {
  new : Double
  old : Double
  both : Double
  /// Of the one minus the other.
  difference : Double
}

///|
let no_overlap : Overlap = { new: 0.0, old: 0.0, both: 0.0, difference: 0.0, }

///|
fn Overlap::sample(new : Double, old : Double) -> Overlap {
  {
    new: new * new,
    old: old * old,
    both: new * old,
    difference: (new - old) * (new - old),
  }
}

///|
impl Add for Overlap with fn add(self, other) {
  {
    new: self.new + other.new,
    old: self.old + other.old,
    both: self.both + other.both,
    difference: self.difference + other.difference,
  }
}

///|
/// Whether they are the same but for the rounding of voices that are added up in another
/// order, which is more than 130 dB below them.
fn Overlap::is_same(self : Overlap) -> Bool {
  self.difference <= self.new.max(self.old) * 1.0e-13
}

///|
/// The energy that is left of the new signal without what the old one gives at the
/// level that fits it best.
fn Overlap::rest(self : Overlap) -> Double {
  if self.old > 0.0 {
    (self.new - self.both * self.both / self.old).max(0.0)
  } else {
    self.new
  }
}

///|
/// What a layer, or the mix, has in common in both versions.
priv struct Overlaps {
  /// `None` for a stretch that moved.
  by_stretch : FixedArray[Overlap?]
  mut elsewhere : Overlap
  /// Whether it is heard where the versions cannot be subtracted.
  mut is_heard_in_moved : Bool
}

///|
fn Comparison::no_overlaps(self : Comparison) -> Overlaps {
  {
    by_stretch: FixedArray::makei(self.stretches.length(), s => {
      if self.is_aligned(self.stretches[s]) {
        Some(no_overlap)
      } else {
        None
      }
    }),
    elsewhere: no_overlap,
    is_heard_in_moved: false,
  }
}

///|
fn Overlaps::add(self : Overlaps, place : Place, overlap : Overlap) -> Unit {
  match place {
    In(s) => self.by_stretch[s] = self.by_stretch[s].map(sum => sum + overlap)
    Elsewhere => self.elsewhere += overlap
    Moved =>
      self.is_heard_in_moved = self.is_heard_in_moved ||
        overlap.new > 0.0 ||
        overlap.old > 0.0
  }
}

///|
/// All that was compared.
fn Overlaps::iter(self : Overlaps) -> Iter[Overlap] {
  self.by_stretch
  .iter()
  .filter_map(overlap => overlap)
  .concat([self.elsewhere].iter())
}

///|
/// Whether there was anything to hear, in either.
fn Overlaps::is_heard(self : Overlaps) -> Bool {
  self.is_heard_in_moved ||
  self.iter().any(overlap => overlap.new > 0.0 || overlap.old > 0.0)
}

///|
/// A layer that both versions have.
priv struct SharedLayer {
  new : Layer
  old : Layer
  is_edited : Bool
  /// The stretches where both use it, by number, and how it sounds in all of them.
  used : Array[Int32]
  new_tone : Tone
  old_tone : Tone
  notes : NoteChanges
  overlaps : Overlaps
}

///|
/// A `LayerPair` that was played.
priv enum PlayedPair {
  Shared(SharedLayer)
  OnlyNew(Layer)
  OnlyOld(Layer)
}

///|
/// Two versions that were played, with what they have in common.
struct Compared {
  comparison : Comparison
  new : Rendering
  old : Rendering
  pairs : Array[PlayedPair]
  mix : Overlaps
}

///|
/// Play both versions side by side. The rendering is that of the new one, as
/// `Job::play` gives it.
pub fn Comparison::play(
  self : Comparison,
  log~ : Bool = false,
) -> (Rendering, Compared) raise RenderFailure {
  let places = self.places()
  let overlaps = self.pairs.map(_ => self.no_overlaps())
  let new = self.new.start(log~, notes=true)
  defer self.new.stop()
  let old = self.old.start(log=false, notes=true) catch {
    error => raise Old(error)
  }
  defer self.old.stop()
  let next_old = () => old.next_block() catch { error => raise Old(error) }
  for new_plays = true, old_plays = true; new_plays || old_plays; {
    let (new_from, old_from) = (new.take.written(), old.take.written())
    let new_plays = new_plays && new.next_block()
    let old_plays = old_plays && next_old()
    let new_frames = new.take.written() - new_from
    let old_frames = old.take.written() - old_from
    // One may play for longer. The other is silent then.
    if new_frames == 0 {
      new.meter.begin_block()
    }
    if old_frames == 0 {
      old.meter.begin_block()
    }
    let from = new_from.max(old_from)
    let frames = new_frames.max(old_frames)
    for each in places {
      let (start, end, place) = each
      let start = (start - from).max(0)
      let end = (end - from).min(frames)
      guard start < end else { continue }
      for p, pair in self.pairs {
        guard pair is Both(new=i, old=j, ..) else { continue }
        let (a, b) = (new.meter.layers[i], old.meter.layers[j])
        guard a.sounding || b.sounding else { continue }
        overlaps[p].add(place, a.overlap(b, start, end))
      }
    }
    continue new_plays, old_plays
  }
  let rendering = new.finish()
  let old_rendering = old.finish() catch { error => raise Old(error) }
  guard! (new.notes, old.notes) is (Some(new_notes), Some(old_notes))
  let new_layers = new.meter.finish()
  let old_layers = old.meter.finish()
  let compared = {
    comparison: self,
    new: rendering,
    old: old_rendering,
    pairs: self.pairs.mapi((p, pair) => {
      match pair {
        Both(new=i, old=j, edited~) => {
          let (a, b) = (new_layers[i], old_layers[j])
          let used = [
            for s, stretch in self.stretches if a.level_in(stretch.in_new())
            is Some(_) &&
            b.level_in(stretch.in_old()) is Some(_) => s
          ]
          let tone = (job : Job, meter : Meter, i, part : (Stretch) -> Int32?) => {
            let windows = used.map(s => {
              job.spec.frames_of(part(self.stretches[s]))
            })
            meter.tone(meter.layers[i], windows)
          }
          Shared({
            new: a,
            old: b,
            is_edited: edited,
            used,
            new_tone: tone(self.new, new.meter, i, Stretch::in_new),
            old_tone: tone(self.old, old.meter, j, Stretch::in_old),
            notes: self.note_changes(
              used,
              new_notes.notes[i],
              old_notes.notes[j],
            ),
            overlaps: overlaps[p],
          })
        }
        New(i) => OnlyNew(new_layers[i])
        Gone(j) => OnlyOld(old_layers[j])
      }
    }),
    mix: self.mix_overlaps(
      places,
      rendering.whole.samples,
      old_rendering.whole.samples,
    ),
  }
  (rendering, compared)
}

///|
/// What two layers have in common in these frames of the block that both have just
/// played.
fn LayerMeter::overlap(
  self : LayerMeter,
  old : LayerMeter,
  start : Int32,
  end : Int32,
) -> Overlap {
  for k in start..<end; sum = no_overlap {
    continue sum +
      Overlap::sample(self.left[k], old.left[k]) +
      Overlap::sample(self.right[k], old.right[k])
  } nobreak {
    sum
  }
}

///|
/// What the two mixes have in common. One may ring for longer.
fn Comparison::mix_overlaps(
  self : Comparison,
  places : Array[(Int32, Int32, Place)],
  new : ArrayView[Float],
  old : ArrayView[Float],
) -> Overlaps {
  let overlaps = self.no_overlaps()
  let length = new.length().max(old.length())
  for each in places {
    let (start, end, place) = each
    let overlap = for i in (start * 2)..<(end * 2).min(length); sum = no_overlap {
      continue sum +
        Overlap::sample(
          new.get(i).map_or(0.0, x => x.to_double()),
          old.get(i).map_or(0.0, x => x.to_double()),
        )
    } nobreak {
      sum
    }
    overlaps.add(place, overlap)
  }
  overlaps
}

///|
/// How the notes of a layer changed in these stretches, where both versions use it.
fn Comparison::note_changes(
  self : Comparison,
  used : Array[Int32],
  new_notes : Array[PlayedNote],
  old_notes : Array[PlayedNote],
) -> NoteChanges {
  let changes = NoteChanges(self.new.spec.tempo)
  for s in used {
    let stretch = self.stretches[s]
    let (i, j) = (stretch.in_new(), stretch.in_old())
    let (new_start, new_end) = self.new.spec.frames_of(i)
    let (old_start, old_end) = self.old.spec.frames_of(j)
    let frames = (new_end - new_start).min(old_end - old_start)
    let notes = (all : Array[PlayedNote], job : Job, part : Int32?, start) => {
      let part_index = part.map(i => job.spec.parts[i].part_index)
      [
        for note in all if note.part_index == part_index &&
        note.frame - start < frames => { ..note, frame: note.frame - start, }
      ]
    }
    changes.compare(
      i
      .map_or(self.new.spec.cycles().start, i => {
        self.new.spec.parts[i].cycles.start
      })
      .to_double(),
      notes(new_notes, self.new, i, new_start),
      notes(old_notes, self.old, j, old_start),
    )
  }
  changes
}
