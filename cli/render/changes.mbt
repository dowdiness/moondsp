///|
/// Half a second.
const NOTICEABLE_RING : Int32 = RATE / 2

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
/// With the parts that share a change together.
fn LevelChanges::to_texts(self : LevelChanges) -> Array[String] {
  let parts : Map[String, Array[String]] = Map([])
  for change in self.told {
    let names = parts.get_or_init(change.1.to_text(), () => [])
    if change.0 is Some(name) {
      names.push(name)
    }
  }
  [
    for text, names in parts => {
      if names.is_empty() {
        text
      } else if names.length() == self.measured && names.length() > 1 {
        "\{text} in every part"
      } else {
        "\{text} in \{some_of(names)}"
      }
    }
  ]
}

///|
/// How loud a sound is beside another, as in `29 dB below`.
fn distance_text(db : Double) -> String {
  let db = db.round().to_int()
  if db > 0 {
    "\{db} dB above"
  } else if db < 0 {
    "\{-db} dB below"
  } else {
    "as loud as"
  }
}

///|
fn Change::to_text(self : Change) -> String {
  match self {
    Joins(parts) => "now also in \{some_of(parts)}"
    Leaves(parts) => "no longer in \{some_of(parts)}"
    Levels(changes) => changes.to_texts().join(", ")
    BesideMix(db, in_parts~) =>
      "\{distance_text(db)} the mix\{if in_parts { " there" } else { "" }}"
    Notes(changes) => changes.to_facts().join("; ")
    NotesOf(layers) => "its notes changed with \{listed(layers)}"
    Brightness(now, was~) => {
      let how = if now > was { "brighter" } else { "darker" }
      "\{how}, \{brightness_text(Some(now))}, was \{brightness_text(Some(was))}"
    }
    Send(name, now, was~) => "\{name} \{fixed(now, 2)}, was \{fixed(was, 2)}"
    Rings(now, was~) =>
      "rings for \{seconds_text(now)} after its end, was \{seconds_text(was)}"
    Rest(rest, parts~) => {
      let place = if parts.is_empty() { "" } else { " in \{some_of(parts)}" }
      match rest {
        All => "another sound than before\{place}"
        Below(db) =>
          "apart from the level, what differs\{place} is \{db.round().to_int()} dB below it"
      }
    }
  }
}

///|
/// What to say of an edited layer.
fn Verdict::to_text(self : Verdict) -> String {
  match self {
    Changed(changes) => changes.map(Change::to_text).join("; ")
    Same => "its own sound is as before, sample for sample"
    SameWhereCompared =>
      "its own sound is as before, sample for sample, as far as that can be compared"
    RingsOn(has_parts=true) =>
      "its own sound is as before, but rings on in another way"
    RingsOn(has_parts=false) => "only rings on here, in another way"
    Nearly => "its own sound is as before, by every measure here"
    NothingMeasured =>
      "its own sound is as before by every measure here, but not compared sample for sample, since its parts moved or are of another length"
    NotShared => "only in parts that one version has, so not compared"
    NotPlayed => "not played here"
  }
}

///|
/// The name of a layer with its line, and what it was called or written as before.
fn Compared::title(self : Compared, layer : SharedLayer) -> String {
  let { new, old, is_edited, .. } = layer
  let notes = [
    ..self.new.line_of(new).map_or([], line => ["line \{line}"]),
    ..if is_edited {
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
        " dB, \{distance_text(in_db(level.energy(), mix))} the mix"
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
fn Rendering::lone_part(self : Rendering, i : Int32) -> String {
  let section = self.sections[i]
  let { level, .. } = section.stats
  let names = [
    for layer in self.layers if layer.sections[i] is Some(_) => layer.name
  ]
  let with_ = if names.is_empty() { "" } else { " with \{some_of(names)}" }
  let unit = if level.is_audible() { " dB" } else { "" }
  "\{section.part_text()} (\{section.name}) at \{section.cycles.start}..\{section.cycles.end}, \{level.text(level.rms)}\{unit}\{with_}"
}

///|
/// The tempo, the repeat and the parts, which decide what can be compared.
fn Compared::frame_lines(self : Compared) -> Array[String] {
  let { comparison: { new, old_tempo, .. }, .. } = self
  let lines = []
  if old_tempo is Some(before) {
    let bpm = plain(new.spec.tempo.bpm())
    lines.push(
      "The tempo is \{bpm} bpm, was \{plain(before.bpm())}. Here the old version is played at \{bpm} bpm too.",
    )
  }
  lines.append(
    if new.is_pattern() {
      self.repeat_lines()
    } else {
      self.part_lines()
    },
  )
  lines
}

///|
/// How a pattern repeats.
fn Compared::repeat_lines(self : Compared) -> Array[String] {
  let { comparison: { new, old_extent, .. }, .. } = self
  let lines = []
  if new.spec.extent != old_extent {
    lines.push(
      "The score \{new.spec.extent.repeat_text()}. The old version \{old_extent.repeat_text()}.",
    )
  }
  if new.spec.range is None && old_extent.cycles() > new.spec.cycles().end {
    lines.push(
      "What the old version plays after cycle \{new.spec.cycles().end} is not compared.",
    )
  }
  lines
}

///|
/// Which parts of a song came, went or moved.
fn Compared::part_lines(self : Compared) -> Array[String] {
  let { comparison: { new, old, stretches, .. }, .. } = self
  let kept_new = stretches.map(Stretch::in_new)
  let kept_old = stretches.map(Stretch::in_old)
  let lines = [
    ..[
      for i in 0..<new.spec.parts.length() if !kept_new.contains(Some(i)) => {
        "New part \{self.new.lone_part(i)}."
      }
    ],
    ..[
      for j in 0..<old.spec.parts.length() if !kept_old.contains(Some(j)) => {
        "Gone is part \{self.old.lone_part(j)}."
      }
    ],
  ]
  let moves : Map[String, Array[String]] = Map([])
  for stretch in stretches {
    guard stretch is Part(new=i, old=j) else { continue }
    let (now, before) = (new.spec.parts[i], old.spec.parts[j])
    let name = part_text(now.part.name, now.part.id)
    if now.part.section != before.part.section {
      lines.push(
        "\{name} plays \{now.part.section}, was \{before.part.section}.",
      )
    }
    // Also of a part that a range cuts.
    let length = (run : @plan.PartRun) => {
      run.part.span.end - run.part.span.start
    }
    if length(now) != length(before) {
      lines.push(
        "\{name} lasts \{cycles_text(length(now))}, was \{length(before)}.",
      )
    }
    let (a, b) = (now.part.span.start, before.part.span.start)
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
  lines
}

///|
/// What to add to "the same" when the versions go on in other ways after what is played.
fn Compared::cut_text(self : Compared) -> String {
  let { new, old_extent, .. } = self.comparison
  if new.is_pattern() &&
    new.spec.range is None &&
    !new.spec.extent.is_repeat_of(old_extent) {
    ", in these cycles"
  } else {
    ""
  }
}

///|
/// Whether what is played once is all that is ever heard of the other one too.
fn Extent::is_repeat_of(self : Extent, other : Extent) -> Bool {
  match (self, other) {
    (OnePass(lead_in~, pass~), OnePass(lead_in=other_lead_in, pass=other_pass)) =>
      other_lead_in <= lead_in &&
      (pass.div_checked(other_pass).is_integer() catch { _ => false })
    _ => self == other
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
fn sentence(text : String) -> String {
  "\{text[:1].to_owned().to_upper()}\{text[1:]}"
}

///|
/// All that is compared.
fn Compared::subject(self : Compared) -> String {
  if self.new.is_whole() {
    "The \{self.new.whole_name()}"
  } else {
    "All played"
  }
}

///|
/// Whether both mixes are the same, sample for sample, from start to end.
fn Compared::is_same(self : Compared) -> Bool {
  self.comparison.is_parallel() &&
  self.mix.iter().all(overlap => overlap.is_same())
}

///|
/// What changed in the mix as a whole, besides its level.
fn Compared::mix_changes(self : Compared) -> Array[Change] {
  let brightness = Change::brightness(
    self.new.stats.brightness,
    self.old.stats.brightness,
  )
  let (now, was) = (self.new.tail_frames, self.old.tail_frames)
  // A range has no ring.
  let ring = if (now - was).abs() >= NOTICEABLE_RING {
    Some(Change::Rings(now, was~))
  } else {
    None
  }
  let rest = if self.comparison.is_parallel() {
    Rest::of(self.mix.iter(), shown).map(rest => Change::Rest(rest, parts=[]))
  } else {
    None
  }
  [brightness, ring, rest].filter_map(change => change)
}

///|
/// The mix, as a whole and in its parts, when it is not the same.
fn Compared::mix_lines(
  self : Compared,
  changes : Array[Change],
) -> Array[String] {
  let { new, old, mix, comparison: { stretches, .. }, .. } = self
  let (now, before) = (new.stats.level, old.stats.level)
  let level = LevelChange::between(now, before).to_text()
  let facts = if now.is_audible() && before.is_audible() {
    let was = (amplitude : (Level) -> Double) => {
      let (now, before) = (
        now.text(amplitude(now)),
        before.text(amplitude(before)),
      )
      if now == before {
        "\{now} dB"
      } else {
        "\{now} dB, was \{before}"
      }
    }
    ["\{level} (\{was(l => l.rms)})", "peak \{was(l => l.peak)}"]
  } else {
    [level]
  }
  facts.append(changes.map(Change::to_text))
  let lines = ["\{self.subject()}: \{facts.join("; ")}."]
  guard !self.comparison.new.is_pattern() else { return lines }
  let levels = LevelChanges(
    stretches.map(stretch => {
      let now = new.level_in(stretch.in_new())
      let before = old.level_in(stretch.in_old())
      (self.name_of(stretch), LevelChange::between(now, before))
    }),
    shown,
  )
  if !levels.told.is_empty() {
    lines.push("\{sentence(levels.to_texts().join("; "))}.")
  }
  let same = [
    for s, stretch in stretches if mix.by_stretch[s] is Some(overlap) &&
    overlap.is_same() => stretch
  ].filter_map(stretch => self.name_of(stretch))
  if !same.is_empty() {
    lines.push("The same, sample for sample: \{some_of(same)}.")
  }
  lines
}

///|
/// What the change did to the sound, which follows the report of the new version.
pub fn Compared::to_lines(self : Compared) -> Array[String] {
  let is_same = self.is_same()
  let edited = [
    for pair in self.pairs if pair is Shared(layer) && layer.is_edited => layer
  ]
  let judged = []
  let told = []
  for pair in self.pairs {
    match pair {
      OnlyNew(layer) => told.push(self.new.lone_layer("New", layer))
      OnlyOld(layer) => told.push(self.old.lone_layer("Gone", layer))
      Shared(layer) => {
        let edits = if layer.is_edited {
          []
        } else {
          edited.filter(other => layer.notes.shares(other.notes))
        }
        let verdict = self.judge(layer, edits.map(other => other.new.name))
        judged.push((layer, verdict))
        if verdict is Changed(_) {
          told.push("\{self.title(layer)}: \{verdict.to_text()}.")
        } else if layer.is_edited {
          told.push(
            "\{self.title(layer)}: \{verdict.to_text()}\{self.cut_text()}.",
          )
        }
      }
    }
  }
  let mix_changes = if is_same { [] } else { self.mix_changes() }
  let others = []
  let name_others = (text : String, is_one : (Verdict) -> Bool) => {
    let names = [
      for each in judged if !each.0.is_edited && is_one(each.1) => {
        self.title(each.0)
      }
    ]
    if !names.is_empty() {
      others.push("\{text}: \{some_of(names)}.")
    }
  }
  name_others("As before, sample for sample", v => v is Same)
  name_others("As before, sample for sample, as far as that can be compared", v => {
    v is SameWhereCompared
  })
  name_others("Nearly as before, with changes too small to tell", v => {
    v is Nearly
  })
  name_others("As before in their parts, but ringing on in another way", v => {
    v is RingsOn(has_parts=true)
  })
  name_others("Only ringing on here, in another way", v => {
    v is RingsOn(has_parts=false)
  })
  name_others(
    "As before by every measure here, but not compared sample for sample, since their parts moved or are of another length",
    v => v is NothingMeasured,
  )
  name_others("Only in parts that one version has, so not compared", v => {
    v is NotShared
  })
  if !is_same &&
    self.comparison.is_parallel() &&
    judged.length() == self.pairs.length() &&
    judged.iter().all(each => each.1 is (Same | NotPlayed)) {
    others.push(
      "No layer sounds different by itself. The change comes after them, from effects, room, delay or master.",
    )
  }
  let notes = []
  if !is_same {
    notes.push(
      "Layers are compared before effects, room, delay and master, and places of notes are fractions of a cycle.",
    )
  }
  let is_rest = (change : Change) => change is Rest(Below(_), ..)
  if mix_changes.iter().any(is_rest) ||
    judged
    .iter()
    .any(each => each.1 is Changed(changes) && changes.iter().any(is_rest)) {
    notes.push(
      "What differs is the new sound without the old one, at the level where they are most alike.",
    )
  }
  let mix = if is_same {
    ["\{self.subject()} sounds the same, sample for sample\{self.cut_text()}."]
  } else {
    self.mix_lines(mix_changes)
  }
  let lines = ["Compared with the old version:"]
  for block in [[..self.frame_lines(), ..mix], told, others, notes] {
    if !block.is_empty() {
      lines.push("")
      lines.append(block)
    }
  }
  lines
}
