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
  { duration: song.duration(), sections, parts, }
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
  let section_entries : Array[
    (@layout.SectionRow, ReadOnlyArray[MemberOrigin])?,
  ] = Array::make(arrangement.sections.length(), None)
  let parts : Array[@layout.PartRecord] = []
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
        let row = @layout.SectionRow(
          self.append(
            @layout.section_words(material, rate=fraction(section.rate.factor)),
            at,
          ),
        )
        ignore(self.append(@layout.name_words(section.id), at))
        section_entries[part.section_index] = Some((row, origins))
        (row, origins)
      }
    }
    part_origins.push(origins)
    parts.push({
      name: self.append(@layout.name_words(part.id), at),
      section: section_pos,
      start: fraction(part.start),
      end: fraction(part.ends_at),
    })
  }
  // The scheduler compares by the ID of a part, but dispatches in source order.
  let by_name = Array::makei(arrangement.parts.length(), i => i)
  by_name.sort_by((a, b) => {
    arrangement.parts[a].id.compare(arrangement.parts[b].id)
  })
  let song : @layout.SongRecord = {
    length: fraction(arrangement.duration),
    parts,
    by_name,
  }
  let table = self.append(song.to_words(), at)
  (table, ReadOnlyArray::from_array(part_origins))
}

///|
fn ScoreWriter::write_header(
  self : ScoreWriter,
  info : SongInfo,
  source_epoch : Int64,
  at : Int32,
) -> Unit raise SongProblem {
  let { bpm, delay, master, layout, .. } = info
  let header : @layout.HeaderRecord = {
    milli_bpm: @build.encode_tempo(bpm) catch {
      error => raise Invalid(None, error.message())
    },
    settings: [
      delay.left_beats,
      delay.right_beats,
      delay.feedback,
      delay.damping,
      master.drive,
      master.compression,
    ],
    kind: match layout {
      Loop => Pattern
      Song(_, repeat~) => if repeat { RepeatingSong } else { Song }
    },
    source_epoch,
  }
  ignore(self.append(header.to_words(), at))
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
  let effects = EffectTable()
  let entry_period_exceeded = Ref(false)
  let (material, origins) = self.write_material(
    root,
    Loop(music),
    at,
    entry_period_exceeded~,
    effects~,
  )
  self.words[@layout.BODY_SLOT] = material.0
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
      self.words[@layout.BODY_SLOT] = table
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
