///|
/// The least change that is told of a layer that was not edited. An edited one has
/// every change told that the report can show.
const NOTICEABLE_DB : Double = 0.5

///|
/// The same for a layer that was moved. Its brightness is measured in windows that then fall
/// elsewhere in its notes.
const NOTICEABLE_BRIGHTNESS_MOVED : Double = 0.1

///|
/// How far below a layer another difference is hardly heard, which level and
/// brightness do not show.
const SLIGHT_DB : Double = -20.0

///|
const NOTICEABLE_BRIGHTNESS : Double = 0.05

///|
/// Of the share that a layer sends to the room or the delay.
const NOTICEABLE_SEND : Double = 0.05

///|
/// Half a second.
const NOTICEABLE_RING : Int32 = RATE / 2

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
fn LevelChange::is_at_least(self : LevelChange, db : Double) -> Bool {
  match self {
    By(change) => change.abs() >= db - 1.0e-6
    Silenced | Heard => true
  }
}

///|
fn LevelChange::to_text(self : LevelChange) -> String {
  match self {
    By(db) if db > 0.0 => "\{fixed(db, 1)} dB louder"
    By(db) if db < 0.0 => "\{fixed(-db, 1)} dB quieter"
    By(_) => "as loud as before"
    Silenced => "silent now"
    Heard => "heard now, was silent"
  }
}

///|
/// How the level changed in each of these parts, the greatest change first, with the
/// parts that share one together.
fn level_facts(
  changes : Array[(String?, LevelChange)],
  least~ : Double,
) -> Array[String] {
  let size = (change : LevelChange) => {
    match change {
      By(db) => db.abs()
      // More than any change of what is heard.
      Silenced | Heard => 1000.0
    }
  }
  let told = changes.filter(change => change.1.is_at_least(least))
  told.mut_view().stable_sort_by((a, b) => size(b.1).compare(size(a.1)))
  let parts : Map[String, Array[String]] = Map([])
  for change in told {
    parts
    .get_or_init(change.1.to_text(), () => [])
    .append(change.0.map_or([], name => [name]))
  }
  [
    for text, names in parts => {
      if names.is_empty() {
        text
      } else if names.length() == changes.length() && names.length() > 1 {
        "\{text} in every part"
      } else {
        "\{text} in \{some_of(names)}"
      }
    }
  ]
}

///|
/// How loud a sound of this energy is beside another, as in `29 dB below`.
fn distance_text(energy : Double, other : Double) -> String {
  let db = (10.0 * @math.log10(energy / other)).round().to_int()
  if db > 0 {
    "\{db} dB above"
  } else if db < 0 {
    "\{-db} dB below"
  } else {
    "as loud as"
  }
}

///|
/// What a sound has that the old one, at the level that fits best, has not.
/// `None` when that is nothing, also where it is silent.
fn rest_in_db(overlaps : Iter[Overlap]) -> Double? {
  let (rest, energy, is_same) = overlaps.fold(init=(0.0, 0.0, true), (
    sum,
    overlap,
  ) => (sum.0 + overlap.rest(), sum.1 + overlap.new, sum.2 && overlap.is_same()))
  guard !is_same && rest > energy * 1.0e-10 else { return None }
  Some(10.0 * @math.log10(rest / energy))
}

///|
const WHAT_DIFFERS : String = "apart from the level, what differs is"

///|
fn rest_text(db : Double) -> String {
  if db > -3.0 {
    "another sound than before"
  } else {
    "\{WHAT_DIFFERS} \{(-db).round().to_int()} dB below it"
  }
}

///|
/// What there is to say of a layer that both versions have.
priv struct LayerReport {
  facts : Array[String]
  /// Whether some part that both have uses it in either.
  is_compared : Bool
  /// Whether it can be known that its sound and its sends are the same.
  is_same : Bool
  /// Or at least in the parts that use it, before it rings on.
  is_same_in_parts : Bool
  is_aligned : Bool
}

///|
/// The level of a layer in a stretch, `None` where it is not used.
fn level_in(layer : Layer, run : @plan.PartRun?, index : Int32) -> Level? {
  if run is Some(_) {
    layer.sections[index]
  } else {
    layer.level
  }
}

///|
fn Stretch::name(self : Stretch) -> String? {
  self.new.map(run => part_text(run.part.name, run.part.id))
}

///|
/// Whether two layers of a version share notes that changed.
fn shares(a : (Set[Int32], Set[Int32]), b : (Set[Int32], Set[Int32])) -> Bool {
  a.0.iter().any(note => b.0.contains(note)) ||
  a.1.iter().any(note => b.1.contains(note))
}

///|
fn Compared::note_changes(
  self : Compared,
  new : Int32,
  old : Int32,
) -> NoteChanges {
  let { comparison, new_layers, old_layers, .. } = self
  let changes = NoteChanges(comparison.new.spec.tempo)
  guard comparison.new.is_pattern() == comparison.old.is_pattern() else {
    return changes
  }
  for stretch in comparison.stretches {
    guard level_in(new_layers[new], stretch.new, stretch.new_index) is Some(_) &&
      level_in(old_layers[old], stretch.old, stretch.old_index) is Some(_) else {
      continue
    }
    let frames = (stretch.new_frames.1 - stretch.new_frames.0).min(
      stretch.old_frames.1 - stretch.old_frames.0,
    )
    let notes = (all : Array[PlayedNote], run : @plan.PartRun?, from) => {
      let part_index = run.map(run => run.part_index)
      [
        for note in all if note.part_index == part_index &&
        note.frame - from < frames => { ..note, frame: note.frame - from, }
      ]
    }
    changes.compare(
      stretch.new
      .map_or(comparison.new.spec.cycles().start, run => run.cycles.start)
      .to_double(),
      notes(self.new_notes[new], stretch.new, stretch.new_frames.0),
      notes(self.old_notes[old], stretch.old, stretch.old_frames.0),
    )
  }
  changes
}

///|
/// Everything that changed in a layer. `notes` are the changes of its notes, unless
/// they are told of an edited layer that they also belong to.
fn Compared::report_on(
  self : Compared,
  pair : Int32,
  new : Int32,
  old : Int32,
  edited~ : Bool,
  notes~ : Array[String],
) -> LayerReport {
  let { comparison: { stretches, .. }, new_layers, old_layers, .. } = self
  let (a, b) = (new_layers[new], old_layers[old])
  let facts = []
  let levels = []
  let joins = []
  let leaves = []
  let shared = []
  let mut layer_energy = 0.0
  let mut mix_energy = 0.0
  let least = if edited { 0.1 } else { NOTICEABLE_DB }
  for s, stretch in stretches {
    let name = stretch.name()
    match
      (
        level_in(a, stretch.new, stretch.new_index),
        level_in(b, stretch.old, stretch.old_index),
      ) {
      (Some(now), Some(before)) => {
        shared.push(s)
        let change = LevelChange::between(now, before)
        levels.push((name, change))
        if change.is_at_least(least) {
          layer_energy += now.energy()
          mix_energy += self.new
            .stats_in(stretch.new, stretch.new_index)
            .energy()
        }
      }
      (Some(_), None) => joins.append(name.map_or([], name => [name]))
      (None, Some(_)) => leaves.append(name.map_or([], name => [name]))
      (None, None) => ()
    }
  }
  if !joins.is_empty() {
    facts.push("now also in \{some_of(joins)}")
  }
  if !leaves.is_empty() {
    facts.push("no longer in \{some_of(leaves)}")
  }
  let louder = level_facts(levels, least~)
  if !louder.is_empty() {
    facts.push(louder.join(", "))
    if layer_energy > 0.0 && mix_energy > 0.0 {
      let there = if self.new.sections.is_empty() { "" } else { " there" }
      facts.push("\{distance_text(layer_energy, mix_energy)} the mix\{there}")
    }
  }
  facts.append(notes)
  let is_aligned = shared.iter().all(s => stretches[s].is_aligned())
  facts.append(brightness_facts(a.brightness, b.brightness, is_aligned~))
  let mut sends_as_much = true
  for send in [("room", a.room, b.room), ("delay", a.delay, b.delay)] {
    if (send.1, send.2) is (Some(now), Some(before)) {
      let change = (now - before).abs()
      sends_as_much = sends_as_much && change < 0.005
      if change >= (if edited { 0.005 } else { NOTICEABLE_SEND }) {
        facts.push("\{send.0} \{fixed(now, 2)}, was \{fixed(before, 2)}")
      }
    }
  }
  let overlaps = self.overlaps[pair]
  let is_compared = !shared.is_empty() ||
    !joins.is_empty() ||
    !leaves.is_empty()
  // Also where it only rings, in parts that do not use it and after the end.
  let is_same = is_compared &&
    is_aligned &&
    sends_as_much &&
    overlaps.iter().all(overlap => overlap.is_same())
  let is_same_in_parts = is_aligned &&
    shared.iter().all(s => overlaps[s].is_same())
  // Other notes say why the sound is another.
  if is_aligned &&
    notes.is_empty() &&
    rest_in_db(shared.iter().map(s => overlaps[s])) is Some(db) &&
    db >= (if edited { -60.0 } else { SLIGHT_DB }) {
    facts.push(rest_text(db))
  }
  { facts, is_compared, is_same, is_same_in_parts, is_aligned, }
}

///|
fn Level::energy(self : Level) -> Double {
  self.rms * self.rms * self.frames.to_double()
}

///|
fn brightness_facts(
  new : Double?,
  old : Double?,
  is_aligned~ : Bool,
) -> Array[String] {
  guard (new, old) is (Some(now), Some(before)) else { return [] }
  let least = if is_aligned {
    NOTICEABLE_BRIGHTNESS
  } else {
    NOTICEABLE_BRIGHTNESS_MOVED
  }
  guard (now / before - 1.0).abs() >= least else { return [] }
  let how = if now > before { "brighter" } else { "darker" }
  ["\{how}, \{brightness_text(new)}, was \{brightness_text(old)}"]
}

///|
/// What a part measures in the mix, or all that was played.
fn Rendering::stats_in(
  self : Rendering,
  run : @plan.PartRun?,
  index : Int32,
) -> Level {
  if run is Some(_) {
    self.sections[index].stats.level
  } else {
    self.stats.level
  }
}

///|
/// The name of a layer with its line, and what it was called or written as before.
fn Compared::title(
  self : Compared,
  new : Layer,
  old : Layer,
  edited~ : Bool,
) -> String {
  let notes = [
    ..self.new.line_of(new).map_or([], line => ["line \{line}"]),
    ..if edited {
      ["edited"]
    } else {
      []
    },
    ..if old.name != new.name {
      ["was \{old.name}"]
    } else {
      []
    },
  ]
  if notes.is_empty() {
    new.name
  } else {
    "\{new.name} (\{notes.join(", ")})"
  }
}

///|
/// A layer that only one version has.
fn Rendering::lone_layer(
  self : Rendering,
  word : String,
  layer : Layer,
) -> String {
  let line = self.line_of(layer).map_or("", line => " (line \{line})")
  let text = match layer.level {
    None => ", not played here"
    Some(level) => {
      let names = [
        for i, level in layer.sections if level is Some(_) => {
          self.sections[i].part_text()
        }
      ]
      let place = if names.is_empty() { "" } else { " in \{some_of(names)}" }
      let below = if level.is_audible() {
        let mix = if self.sections.is_empty() {
          self.stats.level.energy()
        } else {
          let mut sum = 0.0
          for i, level in layer.sections {
            if level is Some(_) {
              sum += self.sections[i].stats.level.energy()
            }
          }
          sum
        }
        " dB, \{distance_text(level.energy(), mix)} the mix"
      } else {
        ""
      }
      "\{place}, \{level.text(level.rms)}\{below}"
    }
  }
  "\{word}: \{layer.name}\{line}\{text}."
}

///|
/// A part that only one version has.
fn Rendering::lone_part(
  self : Rendering,
  run : @plan.PartRun,
  index : Int32,
  layers : Array[Layer],
) -> String {
  let { level, .. } = self.sections[index].stats
  let names = [
    for layer in layers if layer.sections[index] is Some(_) => layer.name
  ]
  let with_ = if names.is_empty() { "" } else { " with \{some_of(names)}" }
  let unit = if level.is_audible() { " dB" } else { "" }
  "\{part_text(run.part.name, run.part.id)} (\{run.part.section}) at \{run.cycles.start}..\{run.cycles.end}, \{level.text(level.rms)}\{unit}\{with_}"
}

///|
/// The tempo, the repeat and the parts, which decide what can be compared.
fn Compared::frame_lines(self : Compared) -> Array[String] {
  let { comparison: { new, old, old_tempo, old_extent, stretches, .. }, .. } = self
  let lines = []
  if old_tempo is Some(before) {
    let bpm = new.spec.tempo.bpm()
    lines.push(
      "The tempo is \{plain(bpm)} bpm, was \{plain(before.bpm())}. Here the old version is played at \{plain(bpm)} bpm too.",
    )
  }
  match (new.is_pattern(), old.is_pattern()) {
    (true, true) => {
      let (now, before) = (new.spec.extent, old_extent)
      if now != before {
        lines.push(
          "The score \{now.repeat_text()}. The old version \{before.repeat_text()}.",
        )
      }
      if self.is_old_cut() {
        lines.push(
          "What the old version plays after cycle \{new.spec.cycles().end} is not compared.",
        )
      }
    }
    (false, false) => {
      let kept_new = stretches.map(s => s.new_index)
      let kept_old = stretches.map(s => s.old_index)
      for i, run in new.spec.parts {
        if !kept_new.contains(i) {
          lines.push("New part \{self.new.lone_part(run, i, self.new_layers)}.")
        }
      }
      for j, run in old.spec.parts {
        if !kept_old.contains(j) {
          lines.push(
            "Gone is part \{self.old.lone_part(run, j, self.old_layers)}.",
          )
        }
      }
      let moves : Map[String, Array[String]] = Map([])
      for stretch in stretches {
        guard (stretch.new, stretch.old) is (Some(now), Some(before)) else {
          continue
        }
        let name = part_text(now.part.name, now.part.id)
        if now.part.section != before.part.section {
          lines.push(
            "\{name} plays \{now.part.section}, was \{before.part.section}.",
          )
        }
        let length = (run : @plan.PartRun) => run.cycles.end - run.cycles.start
        if length(now) != length(before) {
          lines.push(
            "\{name} lasts \{cycles_text(length(now))}, was \{length(before)}.",
          )
        }
        let (a, b) = (now.cycles.start, before.cycles.start)
        if a != b {
          let how_far = if a > b {
            "\{cycles_text(a - b)} later"
          } else {
            "\{cycles_text(b - a)} earlier"
          }
          moves.get_or_init(how_far, () => []).push(name)
        }
      }
      for how_far, names in moves {
        lines.push("Now \{how_far}: \{some_of(names)}.")
      }
    }
    (is_pattern, _) => {
      let (now, before) = if is_pattern {
        ("a pattern", "a song")
      } else {
        ("a song", "a pattern")
      }
      lines.push(
        "The score is \{now}, was \{before}. All of each is compared, but not the notes.",
      )
    }
  }
  lines
}

///|
/// Whether the old version is a pattern that goes on after what is compared, before it
/// repeats.
fn Compared::is_old_cut(self : Compared) -> Bool {
  let { new, old, old_extent, .. } = self.comparison
  new.is_pattern() &&
  old.is_pattern() &&
  new.spec.range is None &&
  old_extent.cycles() > new.spec.cycles().end
}

///|
/// What to add to "the same" when the old version has more.
fn Compared::cut_text(self : Compared) -> String {
  if self.is_old_cut() {
    ", in these cycles"
  } else {
    ""
  }
}

///|
fn Extent::repeat_text(self : Extent) -> String {
  match self {
    OnePass(pass~, ..) | LongPass(pass~, ..) =>
      "repeats every \{every_text(pass)}"
    WholeSong(_) | NoRepeat => "has no repeat"
  }
}

///|
/// What the two mixes have in common in each window. One may ring for longer.
fn Compared::mix_overlaps(self : Compared) -> Array[Overlap?] {
  let new = self.new.whole.samples
  let old = self.old.whole.samples
  self.comparison
  .windows()
  .map(window => {
    window.map(window => {
      let end = (window.1 * 2).min(new.length().max(old.length()))
      for i in (window.0 * 2)..<end; sum = no_overlap {
        continue sum.add(
            new.get(i).map_or(0.0, x => x.to_double()),
            old.get(i).map_or(0.0, x => x.to_double()),
          )
      } nobreak {
        sum
      }
    })
  })
}

///|
fn sentence(text : String) -> String {
  "\{text[:1].to_owned().to_upper()}\{text[1:]}"
}

///|
/// The mix, as a whole and in its parts.
fn Compared::mix_lines(
  self : Compared,
  overlaps : Array[Overlap?],
  is_all_same~ : Bool,
) -> Array[String] {
  let { new, old, comparison: { stretches, .. }, .. } = self
  let whole = new.whole_name()
  let whole = if whole == "all played" { whole } else { "the \{whole}" }
  if is_all_same {
    return [
      "\{sentence(whole)} sounds the same, sample for sample\{self.cut_text()}.",
    ]
  }
  let (a, b) = (new.stats, old.stats)
  let facts = []
  let levels = (now : String, before : String) => {
    if now == before {
      "\{now} dB"
    } else {
      "\{now} dB, was \{before}"
    }
  }
  let text = (stats : Stats, amplitude) => stats.level.text(amplitude)
  let change = LevelChange::between(a.level, b.level)
  let now = text(a, a.level.rms)
  let before = text(b, b.level.rms)
  facts.push(
    if now == "silent" || before == "silent" {
      change.to_text()
    } else {
      "\{change.to_text()} (\{levels(now, before)})"
    },
  )
  if a.level.is_audible() && b.level.is_audible() {
    facts.push("peak \{levels(text(a, a.level.peak), text(b, b.level.peak))}")
  }
  let is_parallel = self.comparison.is_parallel()
  facts.append(
    brightness_facts(a.brightness, b.brightness, is_aligned=is_parallel),
  )
  if self.comparison.new.spec.range is None &&
    (new.tail_frames - old.tail_frames).abs() >= NOTICEABLE_RING {
    facts.push(
      "rings for \{seconds_text(new.tail_frames)} after its end, was \{seconds_text(old.tail_frames)}",
    )
  }
  if is_parallel && rest_in_db(overlaps.iter().filter_map(o => o)) is Some(db) {
    facts.push(rest_text(db))
  }
  let lines = ["\{sentence(whole)}: \{facts.join("; ")}."]
  guard !new.sections.is_empty() && !old.sections.is_empty() else {
    return lines
  }
  let changes = level_facts(
    stretches.map(stretch => {
      let now = new.stats_in(stretch.new, stretch.new_index)
      let before = old.stats_in(stretch.old, stretch.old_index)
      (stretch.name(), LevelChange::between(now, before))
    }),
    least=0.1,
  )
  if !changes.is_empty() {
    lines.push("\{sentence(changes.join("; "))}.")
  }
  let same = overlaps
    .iter()
    .zip(stretches.iter())
    .filter(each => each.0 is Some(overlap) && overlap.is_same())
    .filter_map(each => each.1.name())
    .collect()
  if !same.is_empty() {
    lines.push("The same, sample for sample: \{some_of(same)}.")
  }
  lines
}

///|
/// What the change did to the sound, which follows the report of the new version.
pub fn Compared::to_lines(self : Compared) -> Array[String] {
  let { comparison: { pairs, .. }, new_layers, old_layers, .. } = self
  let overlaps = self.mix_overlaps()
  let is_parallel = self.comparison.is_parallel()
  let is_all_same = is_parallel &&
    overlaps.iter().all(overlap => overlap is Some(o) && o.is_same())
  let changes = pairs.map(pair => {
    match pair {
      Both(new~, old~, ..) => Some(self.note_changes(new, old))
      New(_) | Gone(_) => None
    }
  })
  let changed = changes.map(c => c.map_or((Set([]), Set([])), c => c.changed()))
  let edited = [
    for p, pair in pairs if pair is Both(new~, edited=true, ..) => {
      (new_layers[new].name, changed[p])
    }
  ]
  let told = []
  let same = []
  let similar = []
  let moved = []
  let elsewhere = []
  let mut are_layers_same = is_parallel
  for p, pair in pairs {
    match pair {
      New(i) => {
        are_layers_same = false
        told.push(self.new.lone_layer("New", new_layers[i]))
      }
      Gone(j) => {
        are_layers_same = false
        told.push(self.old.lone_layer("Gone", old_layers[j]))
      }
      Both(new=i, old=j, edited=is_edited) => {
        let (a, b) = (new_layers[i], old_layers[j])
        // Neither is played in this range.
        guard a.level is Some(_) || b.level is Some(_) || is_edited else {
          continue
        }
        let by = if is_edited {
          []
        } else {
          edited.filter(e => shares(changed[p], e.1)).map(e => e.0)
        }
        let notes = if by.is_empty() {
          changes[p].unwrap().to_facts()
        } else {
          ["its notes changed with \{listed(by)}"]
        }
        let report = self.report_on(p, i, j, edited=is_edited, notes~)
        let title = self.title(a, b, edited=is_edited)
        are_layers_same = are_layers_same &&
          report.is_same &&
          report.facts.is_empty()
        if !report.facts.is_empty() {
          told.push("\{title}: \{report.facts.join("; ")}.")
        } else if is_edited {
          let what = if a.level is None && b.level is None {
            "not played here"
          } else if !report.is_compared {
            "only in parts that one version has, so not compared"
          } else if report.is_same {
            "its own sound is as before, sample for sample"
          } else if report.is_same_in_parts {
            "its own sound is as before, but rings on in another way"
          } else {
            "its own sound is as before, by every measure here"
          }
          told.push("\{title}: \{what}\{self.cut_text()}.")
        } else if !report.is_compared {
          elsewhere.push(title)
        } else if report.is_same {
          same.push(title)
        } else if report.is_aligned {
          similar.push(title)
        } else {
          moved.push(title)
        }
      }
    }
  }
  let lines = [
    "Compared with the old version:",
    "",
    ..self.frame_lines(),
    ..self.mix_lines(overlaps, is_all_same~),
  ]
  if !told.is_empty() {
    lines.push("")
    lines.append(told)
  }
  let others = []
  if !same.is_empty() {
    others.push("As before, sample for sample: \{some_of(same)}.")
  }
  if !similar.is_empty() {
    others.push(
      "Not edited and nearly as before, within \{NOTICEABLE_DB} dB: \{some_of(similar)}.",
    )
  }
  if !moved.is_empty() {
    others.push(
      "Not edited and as before by every measure here, in parts that moved: \{some_of(moved)}.",
    )
  }
  if !elsewhere.is_empty() {
    others.push(
      "Only in parts that one version has, so not compared: \{some_of(elsewhere)}.",
    )
  }
  if are_layers_same && !is_all_same {
    others.push(
      "No layer sounds different by itself. The change comes after them, from effects, room, delay or master.",
    )
  }
  if !others.is_empty() {
    lines.push("")
    lines.append(others)
  }
  if !is_all_same {
    lines.push("")
    lines.push(
      "Layers are compared before effects, room, delay and master, and places of notes are fractions of a cycle.",
    )
    if lines.iter().any(line => line.contains(WHAT_DIFFERS)) {
      lines.push(
        "What differs is the new sound without the old one, at the level where they are most alike.",
      )
    }
  }
  lines
}
