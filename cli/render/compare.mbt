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
/// What both versions have: a part, or all they play where there are no parts.
priv struct Stretch {
  new : @plan.PartRun?
  old : @plan.PartRun?
  /// Its frames in each.
  new_frames : (Int32, Int32)
  old_frames : (Int32, Int32)
  /// Its places among the sections of each rendering.
  new_index : Int32
  old_index : Int32
}

///|
/// Whether it is played at the same time in both, so that the sounds can be
/// subtracted. A part that starts elsewhere starts at another fraction of a frame.
fn Stretch::is_aligned(self : Stretch) -> Bool {
  self.new_frames == self.old_frames
}

///|
/// Prepare to say what changed from `old` to this score.
pub fn Job::compare(
  self : Job,
  old : @check.AcceptedScore,
) -> Comparison raise RenderFailure {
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
    job.is_pattern() &&
    job.spec.cycles() != self.spec.cycles() {
    Job(old, range=self.spec.cycles()) catch {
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
/// Whether both play the same cycles of the same parts.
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
    a.cycles.start - a.part.span.start == b.cycles.start - b.part.span.start
  })
}

///|
fn parts_of(spec : @plan.RenderSpec) -> String {
  if spec.parts.is_empty() {
    "a pattern"
  } else {
    some_of(
      spec.parts.map(run => {
        let name = part_text(run.part.name, run.part.id)
        let from = run.cycles.start - run.part.span.start
        if from.is_zero() {
          name
        } else {
          "\{name} from its cycle \{from}"
        }
      }),
    )
  }
}

///|
fn stretches(new : Job, old : Job) -> Array[Stretch] {
  if new.spec.parts.is_empty() || old.spec.parts.is_empty() {
    return [
      {
        new: None,
        old: None,
        new_frames: (0, new.spec.window.onsets_until),
        old_frames: (0, old.spec.window.onsets_until),
        new_index: 0,
        old_index: 0,
      },
    ]
  }
  let stretches = []
  for i, run in new.spec.parts {
    guard old.spec.parts.search_by(other => other.part.id == run.part.id)
      is Some(j) else {
      continue
    }
    let other = old.spec.parts[j]
    stretches.push({
      new: Some(run),
      old: Some(other),
      new_frames: (run.start, run.end),
      old_frames: (other.start, other.end),
      new_index: i,
      old_index: j,
    })
  }
  stretches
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
fn Overlap::add(self : Overlap, new : Double, old : Double) -> Overlap {
  {
    new: self.new + new * new,
    old: self.old + old * old,
    both: self.both + new * old,
    difference: self.difference + (new - old) * (new - old),
  }
}

///|
/// Whether they are the same. A layer's voices can be added up in another order, which
/// is off by less than a sample of any file can hold.
fn Overlap::is_same(self : Overlap) -> Bool {
  self.difference <= self.new.max(self.old) * 1.0e-12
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
/// Two versions that were played, with what they have in common.
struct Compared {
  comparison : Comparison
  new : Rendering
  old : Rendering
  /// By layer of the score, played or not.
  new_layers : Array[Layer]
  old_layers : Array[Layer]
  new_notes : FixedArray[Array[PlayedNote]]
  old_notes : FixedArray[Array[PlayedNote]]
  /// By pair and stretch, where the stretch is aligned.
  overlaps : FixedArray[FixedArray[Overlap]]
}

///|
/// Play both versions side by side. The rendering is that of the new one, as
/// `Job::play` gives it.
pub fn Comparison::play(
  self : Comparison,
  log~ : Bool = false,
) -> (Rendering, Compared) raise RenderFailure {
  let overlaps = FixedArray::makei(self.pairs.length(), _ => {
    FixedArray::make(self.stretches.length(), no_overlap)
  })
  let new = self.new.start(log~, notes=true)
  defer self.new.stop()
  let old = self.old.start(log=false, notes=true) catch {
    error => raise Old(error)
  }
  defer self.old.stop()
  let next_old = () => old.next_block() catch { error => raise Old(error) }
  for new_plays = true, old_plays = true; new_plays || old_plays; {
    let from = new.take.written()
    let is_together = new_plays && old_plays && from == old.take.written()
    let new_plays = new_plays && new.next_block()
    let old_plays = old_plays && next_old()
    if is_together {
      let frames = (new.take.written() - from).min(old.take.written() - from)
      self.overlap(overlaps, new.meter, old.meter, from, frames)
    }
    continue new_plays, old_plays
  }
  let rendering = new.finish()
  guard! (new.notes, old.notes) is (Some(new_notes), Some(old_notes))
  let compared = {
    comparison: self,
    new: rendering,
    old: old.finish() catch {
      error => raise Old(error)
    },
    new_layers: new.meter.finish(),
    old_layers: old.meter.finish(),
    new_notes: new_notes.notes,
    old_notes: old_notes.notes,
    overlaps,
  }
  (rendering, compared)
}

///|
/// Compare each layer in the block of `frames` that both have just played.
fn Comparison::overlap(
  self : Comparison,
  overlaps : FixedArray[FixedArray[Overlap]],
  new : Meter,
  old : Meter,
  from : Int32,
  frames : Int32,
) -> Unit {
  for s, stretch in self.stretches {
    guard stretch.is_aligned() else { continue }
    let start = (stretch.new_frames.0 - from).max(0)
    let end = (stretch.new_frames.1 - from).min(frames)
    guard start < end else { continue }
    for p, pair in self.pairs {
      guard pair is Both(new=i, old=j, ..) else { continue }
      let a = new.layers[i]
      let b = old.layers[j]
      guard a.sounding || b.sounding else { continue }
      overlaps[p][s] = for k in start..<end; sum = overlaps[p][s] {
        continue sum.add(a.left[k], b.left[k]).add(a.right[k], b.right[k])
      } nobreak {
        sum
      }
    }
  }
}
