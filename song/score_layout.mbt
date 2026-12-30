///|
/// Mini identities already use the ASCII identity alphabet (ADR-0032).
/// Length followed by high-byte-first words has String::compare's shortlex
/// order even when the worker compares the packed Int32s directly.
fn ScoreWriter::identity(
  self : ScoreWriter,
  id : String,
  at : Int32,
) -> Int32 raise SongProblem {
  let start = self.reserve(1, at)
  self.words[start] = id.length()
  for i = 0; i < id.length(); i = i + 4 {
    let mut word = 0
    for j in 0..<(id.length() - i).min(4) {
      word = word | (id[i + j].to_int() << (24 - 8 * j))
    }
    let pos = self.reserve(1, at)
    self.words[pos] = word
  }
  start
}

///|
/// True when two sections represent the same emitted section body (same ID,
/// rate, and layer contents by identity), including resized fills that share
/// a section's layers with a different `length_cycles`.
fn[C] same_section_body(
  a : @timeline.Section[C],
  b : @timeline.Section[C],
  same_content~ : (C, C) -> Bool = physical_equal,
) -> Bool {
  if physical_equal(a, b) {
    return true
  }
  if a.id() != b.id() || a.rate() != b.rate() {
    return false
  }
  let la = a.layers()
  let lb = b.layers()
  if la.length() != lb.length() {
    return false
  }
  for i in 0..<la.length() {
    if la[i].id != lb[i].id || !same_content(la[i].content, lb[i].content) {
      return false
    }
  }
  true
}

///|
priv struct WrittenSection {
  id : String
  rate : @pattern.TimeScale
  root : WrittenNode
  at : Int32
}

///|
priv struct WrittenPart {
  id : String
  section_index : Int32
  start : @time.Rational
  ends_at : @time.Rational
}

///|
priv struct WrittenArrangement {
  duration : @time.Rational
  repeat : Bool
  sections : Array[WrittenSection]
  parts : Array[WrittenPart]
}

///|
priv enum WrittenBody {
  Loop(WrittenNode, Int32)
  Arrangement(WrittenArrangement)
}

///|
/// Expressions already emitted into a `ScoreWriter` buffer, unified across
/// text and programmatic scores so projection checks and layout share one path.
priv struct WrittenScore {
  body : WrittenBody
  at : Int32
}

///|
fn[C] collect_written_arrangement(
  song : @timeline.Timeline[C],
  repeat : Bool,
  emit_section : (@timeline.Section[C]) -> (WrittenNode, Int32) raise SongProblem,
  same_content~ : (C, C) -> Bool = physical_equal,
) -> WrittenArrangement raise SongProblem {
  let seen : Array[@timeline.Section[C]] = []
  let sections : Array[WrittenSection] = []
  let parts : Array[WrittenPart] = []
  for part in song.occurrences() {
    let section = part.section
    let section_index = match
      seen.search_by(existing => {
        same_section_body(existing, section, same_content~)
      }) {
      Some(idx) => idx
      None => {
        let (root, at) = emit_section(section)
        let idx = sections.length()
        seen.push(section)
        sections.push({ id: section.id().0, rate: section.rate(), root, at, })
        idx
      }
    }
    parts.push({
      id: part.id.0,
      section_index,
      start: part.start(),
      ends_at: part.end(),
    })
  }
  { duration: song.duration(), repeat, sections, parts, }
}

///|
/// A section owns its root and rate. A part, even a resized fill, owns the
/// span. Sections with the same emitted body are emitted once and shared.
fn ScoreWriter::write_arrangement(
  self : ScoreWriter,
  arrangement : WrittenArrangement,
  at : Int32,
  effects~ : EffectTable,
) -> (Int32, ReadOnlyArray[ReadOnlyArray[MemberOrigin]]) raise SongProblem {
  let section_entries : Array[(Int32, ReadOnlyArray[MemberOrigin])?] = Array::make(
    arrangement.sections.length(),
    None,
  )
  let labels : Array[(Int32, Int32)] = []
  let part_origins : Array[ReadOnlyArray[MemberOrigin]] = []
  for part in arrangement.parts {
    let (section_pos, origins) = match section_entries[part.section_index] {
      Some(entry) => entry
      None => {
        let section = arrangement.sections[part.section_index]
        let (material, origins) = self.write_material(
          section.root,
          Section,
          at,
          entry_period_exceeded=Ref(false),
          effects~,
          section=part.section_index,
        )
        let start = self.reserve(1, at)
        self.words[start] = material
        self.write_rational(section.rate.factor, at)
        ignore(self.identity(section.id, at))
        section_entries[part.section_index] = Some((start, origins))
        (start, origins)
      }
    }
    part_origins.push(origins)
    labels.push((self.identity(part.id, at), section_pos))
  }
  let table = self.used
  self.write_rational(arrangement.duration, at)
  let count = self.reserve(1, at)
  self.words[count] = arrangement.parts.length()
  // The scheduler compares by the ID of a part, but dispatches in source order.
  let order = Array::makei(arrangement.parts.length(), i => i)
  order.sort_by((a, b) => {
    arrangement.parts[a].id.compare(arrangement.parts[b].id)
  })
  let index = self.reserve(order.length(), at)
  for i, row in order {
    self.words[index + i] = row
  }
  for i, part in arrangement.parts {
    let row = self.reserve(2, at)
    self.words[row] = labels[i].0
    self.words[row + 1] = labels[i].1
    self.write_rational(part.start, at)
    self.write_rational(part.ends_at, at)
  }
  (table, ReadOnlyArray::from_array(part_origins))
}

///|
fn ScoreWriter::write_header(
  self : ScoreWriter,
  info : SongInfo,
  at : Int32,
) -> Unit raise SongProblem {
  let header = self.reserve(2, at)
  self.words[header] = @build.encode_tempo(info.bpm) catch {
    error => raise Invalid(None, error.message())
  }
  self.words[header + 1] = 1000000
  for
    value in [
      info.delay.left_beats,
      info.delay.right_beats,
      info.delay.feedback,
      info.delay.damping,
      info.master.drive,
      info.master.compression,
    ] {
    self.write_int64(value.reinterpret_as_int64(), at)
  }
  ignore(self.reserve(2, at))
}

///|
priv struct ProjectedScore {
  music : MusicGraph?
  member_origins : ReadOnlyArray[ReadOnlyArray[MemberOrigin]]
  effects : @compiled.WrittenEffects
  entry_period_exceeded : Bool
}

///|
fn ScoreWriter::project_loop(
  self : ScoreWriter,
  root : WrittenNode,
  at : Int32,
) -> ProjectedScore raise SongProblem {
  let music : MusicGraph = { nodes: [], whole: Map([]), members: [], }
  self.words[@layout.HEADER_KIND] = @layout.KIND_PATTERN
  let effects = EffectTable()
  let entry_period_exceeded = Ref(false)
  let (material, origins) = self.write_material(
    root,
    Loop(music),
    at,
    entry_period_exceeded~,
    effects~,
  )
  self.words[@layout.HEADER_BODY] = material
  {
    music: Some(music),
    member_origins: [origins],
    effects: effects.finish([0]),
    entry_period_exceeded: entry_period_exceeded.val,
  }
}

///|
fn ScoreWriter::project(
  self : ScoreWriter,
  written : WrittenScore,
) -> ProjectedScore raise SongProblem {
  match written.body {
    Loop(root, _) => self.project_loop(root, written.at)
    Arrangement(arrangement) => {
      let effects = EffectTable()
      let (table, member_origins) = self.write_arrangement(
        arrangement,
        written.at,
        effects~,
      )
      self.words[@layout.HEADER_KIND] = if arrangement.repeat {
        @layout.KIND_REPEATING_SONG
      } else {
        @layout.KIND_SONG
      }
      self.words[@layout.HEADER_BODY] = table
      {
        music: None,
        member_origins,
        effects: effects.finish(
          arrangement.parts.map(part => part.section_index),
        ),
        entry_period_exceeded: false,
      }
    }
  }
}
