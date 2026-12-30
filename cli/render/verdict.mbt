///|
/// The least changes that are told. Those of brightness are the same for all.
priv struct Least {
  /// In dB.
  level : Double
  /// Of the share that a layer sends to the room or the delay.
  send : Double
  /// How far below a layer, in dB, its rest is heard at least.
  rest : Double
}

///|
/// All that the report can show, for what was edited and for the mix.
let shown : Least = { level: 0.1, send: 0.005, rest: -60.0, }

///|
/// What can be heard, for a layer that is known not to be edited.
let noticeable : Least = { level: 0.5, send: 0.05, rest: -20.0, }

///|
/// As a share of it.
const NOTICEABLE_BRIGHTNESS : Double = 0.05

///|
/// How a level changed, in the tenths of a dB that the report shows.
priv enum LevelChange {
  By(Double)
  Silenced
  Heard
}

///|
fn LevelChange::between(new : Level, old : Level) -> LevelChange {
  match (new.is_audible(), old.is_audible()) {
    (true, true) => {
      let tenths = (level : Level) => {
        (amplitude_in_db(level.rms) * 10.0).round()
      }
      By((tenths(new) - tenths(old)) / 10.0)
    }
    (true, false) => Heard
    (false, true) => Silenced
    (false, false) => By(0.0)
  }
}

///|
/// How much it is, in dB. More than any other when a sound comes or goes.
fn LevelChange::size(self : LevelChange) -> Double {
  match self {
    By(db) => db.abs()
    Silenced | Heard => @double.infinity
  }
}

///|
/// Level changes that are told, of this many that were measured.
priv struct LevelChanges {
  /// Each with its part, the greatest first.
  told : Array[(String?, LevelChange)]
  measured : Int32
}

///|
fn LevelChanges::LevelChanges(
  changes : Array[(String?, LevelChange)],
  least : Least,
) -> LevelChanges {
  let told = changes.filter(change => change.1.size() >= least.level - 1.0e-6)
  told.mut_view().stable_sort_by((a, b) => b.1.size().compare(a.1.size()))
  { told, measured: changes.length(), }
}

///|
/// One thing that changed in a layer or in the mix.
priv enum Change {
  /// The parts that use the layer now and did not, and the other way round.
  Joins(Array[String])
  Leaves(Array[String])
  Levels(LevelChanges)
  /// How loud a layer is beside the mix where its level changed, in dB.
  BesideMix(Double, in_parts~ : Bool)
  Notes(NoteChanges)
  /// They changed as those of these layers, which were edited.
  NotesOf(Array[String])
  Brightness(Double, was~ : Double)
  Send(String, Double, was~ : Double)
  /// For how many frames the mix rings after the end.
  Rings(Int32, was~ : Int32)
  /// In these parts, or in all when there are none.
  Rest(Rest, parts~ : Array[String])
}

///|
/// What a sound has that the old one, at the level that fits best, has not.
priv enum Rest {
  /// This far below the sound, in dB.
  Below(Double)
  /// Nearly all of it.
  All
}

///|
/// `None` when nothing is left, also where it is silent, or less than is told.
fn Rest::of(overlaps : Iter[Overlap], least : Least) -> Rest? {
  let (rest, energy, is_same) = overlaps.fold(init=(0.0, 0.0, true), (
    sum,
    overlap,
  ) => (sum.0 + overlap.rest(), sum.1 + overlap.new, sum.2 && overlap.is_same()))
  guard !is_same && energy > 0.0 else { return None }
  let db = 10.0 * @math.log10(rest / energy)
  if db > -3.0 {
    Some(All)
  } else if db >= least.rest {
    Some(Below(-db))
  } else {
    None
  }
}

///|
fn Change::brightness(new : Double?, old : Double?) -> Change? {
  if (new, old) is (Some(now), Some(was)) &&
    (now / was - 1.0).abs() >= NOTICEABLE_BRIGHTNESS {
    Some(Brightness(now, was~))
  } else {
    None
  }
}

///|
/// What became of a layer that both versions have.
priv enum Verdict {
  Changed(Array[Change])
  /// The same, sample for sample, wherever it is heard.
  Same
  /// The same, but it is also heard where a part came, went or moved.
  SameWhereCompared
  /// It rings in another way where no part uses it, and is the same in its parts if it has
  /// some.
  RingsOn(has_parts~ : Bool)
  /// Another sound, by less than is told.
  Nearly
  /// Nothing measured changed, and all of its parts moved.
  NothingMeasured
  /// Used only in parts that one version has.
  NotShared
  /// Not heard, and used in no part that is played.
  NotPlayed
}

///|
/// Judge a layer. Its notes may have changed with those of `edits`, which are edited
/// layers.
fn Compared::judge(
  self : Compared,
  layer : SharedLayer,
  edits : Array[String],
) -> Verdict {
  let { new, old, used, new_tone, old_tone, overlaps, .. } = layer
  let { stretches, .. } = self.comparison
  // What is outside every let has no code that says whether it was edited.
  let least = if layer.is_edited || new.at is None { shown } else { noticeable }
  let changes = []
  let parts_of = (is_one : (Bool, Bool) -> Bool) => {
    stretches.filter_map(stretch => {
      let is_now = new.level_in(stretch.in_new()) is Some(_)
      let was = old.level_in(stretch.in_old()) is Some(_)
      if is_one(is_now, was) {
        self.name_of(stretch)
      } else {
        None
      }
    })
  }
  let joins = parts_of((is_now, was) => is_now && !was)
  let leaves = parts_of((is_now, was) => was && !is_now)
  if !joins.is_empty() {
    changes.push(Joins(joins))
  }
  if !leaves.is_empty() {
    changes.push(Leaves(leaves))
  }
  if used.is_empty() && changes.is_empty() {
    if new.level is Some(_) || old.level is Some(_) {
      return NotShared
    }
    if !overlaps.is_heard() {
      return NotPlayed
    }
  }
  let levels = []
  let mut layer_energy = 0.0
  let mut mix_energy = 0.0
  for s in used {
    let stretch = stretches[s]
    guard! (new.level_in(stretch.in_new()), old.level_in(stretch.in_old()))
      is (Some(now), Some(before))
    let change = LevelChange::between(now, before)
    levels.push((self.name_of(stretch), change))
    if change.size() >= least.level - 1.0e-6 {
      layer_energy += now.energy()
      mix_energy += self.new.level_in(stretch.in_new()).energy()
    }
  }
  let levels = LevelChanges(levels, least)
  if !levels.told.is_empty() {
    changes.push(Levels(levels))
    if layer_energy > 0.0 && mix_energy > 0.0 {
      changes.push(
        BesideMix(
          in_db(layer_energy, mix_energy),
          in_parts=!self.new.sections.is_empty(),
        ),
      )
    }
  }
  let has_other_notes = !layer.notes.is_empty()
  if !edits.is_empty() {
    changes.push(NotesOf(edits))
  } else if has_other_notes {
    changes.push(Notes(layer.notes))
  }
  if Change::brightness(new_tone.brightness, old_tone.brightness)
    is Some(change) {
    changes.push(change)
  }
  let mut sends_as_much = true
  for
    send in [
      ("room", new_tone.room, old_tone.room),
      ("delay", new_tone.delay, old_tone.delay),
    ] {
    if send is (name, Some(now), Some(was)) {
      let change = (now - was).abs()
      sends_as_much = sends_as_much && change < shown.send
      if change >= least.send {
        changes.push(Send(name, now, was~))
      }
    }
  }
  // Where the sounds could be subtracted.
  let subtracted = used.filter(s => overlaps.by_stretch[s] is Some(_))
  let in_parts = subtracted.filter_map(s => overlaps.by_stretch[s])
  // Other notes say why the sound is another.
  if !has_other_notes && Rest::of(in_parts.iter(), least) is Some(rest) {
    let parts = if subtracted.length() == used.length() {
      []
    } else {
      subtracted.filter_map(s => self.name_of(stretches[s]))
    }
    changes.push(Rest(rest, parts~))
  }
  if !changes.is_empty() {
    Changed(changes)
  } else if subtracted.is_empty() && !used.is_empty() {
    NothingMeasured
  } else if !sends_as_much || !in_parts.iter().all(Overlap::is_same) {
    Nearly
  } else if !overlaps.iter().all(Overlap::is_same) {
    RingsOn(has_parts=!used.is_empty())
  } else if overlaps.is_heard_in_moved {
    SameWhereCompared
  } else {
    Same
  }
}

///|
/// How far one energy is above another.
fn in_db(energy : Double, other : Double) -> Double {
  10.0 * @math.log10(energy / other)
}

///|
fn Level::energy(self : Level) -> Double {
  self.rms * self.rms * self.frames.to_double()
}

///|
/// The mix over one of the sections, or over all that is played.
fn Rendering::level_in(self : Rendering, section : Int32?) -> Level {
  match section {
    None => self.stats.level
    Some(i) => self.sections[i].stats.level
  }
}

///|
/// The part that a stretch is, if it is one.
fn Compared::name_of(self : Compared, stretch : Stretch) -> String? {
  stretch.in_new().map(i => self.new.sections[i].part_text())
}
