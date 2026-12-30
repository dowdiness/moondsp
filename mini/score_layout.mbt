///|
/// Mini identities already use the ASCII identity alphabet (ADR-0032).
/// Length followed by high-byte-first words has String::compare's shortlex
/// order even when the worker compares the packed Int32s directly.
fn ScoreWriter::identity(
  self : ScoreWriter,
  id : String,
  at : Int32,
) -> Int32 raise SourceProblem {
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
fn[C] same_section_body(a : @song.Section[C], b : @song.Section[C]) -> Bool {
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
    if la[i].id != lb[i].id || !physical_equal(la[i].content, lb[i].content) {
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
priv struct WrittenOccurrence {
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
  occurrences : Array[WrittenOccurrence]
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
  song : @song.Song[C],
  repeat : Bool,
  emit_section : (@song.Section[C]) -> (WrittenNode, Int32) raise SourceProblem,
) -> WrittenArrangement raise SourceProblem {
  let seen : Array[@song.Section[C]] = []
  let sections : Array[WrittenSection] = []
  let occurrences : Array[WrittenOccurrence] = []
  for part in song.occurrences() {
    let section = part.section
    let section_index = match
      seen.search_by(existing => same_section_body(existing, section)) {
      Some(idx) => idx
      None => {
        let (root, at) = emit_section(section)
        let idx = sections.length()
        seen.push(section)
        sections.push({ id: section.id().0, rate: section.rate(), root, at, })
        idx
      }
    }
    occurrences.push({
      id: part.id.0,
      section_index,
      start: part.start(),
      ends_at: part.end(),
    })
  }
  { duration: song.duration(), repeat, sections, occurrences, }
}

///|
/// A section owns its root and rate. A part, even a resized fill, owns the
/// span. Sections with the same emitted body are emitted once and shared.
fn ScoreWriter::write_arrangement(
  self : ScoreWriter,
  arrangement : WrittenArrangement,
  at : Int32,
  effects~ : EffectTable,
) -> (Int32, ReadOnlyArray[ReadOnlyArray[MemberOrigin]]) raise SourceProblem {
  let section_entries : Array[(Int32, ReadOnlyArray[MemberOrigin])?] = Array::make(
    arrangement.sections.length(),
    None,
  )
  let labels : Array[(Int32, Int32)] = []
  let part_origins : Array[ReadOnlyArray[MemberOrigin]] = []
  for part in arrangement.occurrences {
    let (section_pos, origins) = match section_entries[part.section_index] {
      Some(entry) => entry
      None => {
        let section = arrangement.sections[part.section_index]
        let (material, origins) = self.write_material(
          section.root,
          Section,
          at,
          effects~,
          section=part.section_index,
        )
        let start = self.reserve(1, at)
        self.words[start] = material
        self.rational(section.rate.factor, at)
        ignore(self.identity(section.id, at))
        section_entries[part.section_index] = Some((start, origins))
        (start, origins)
      }
    }
    part_origins.push(origins)
    labels.push((self.identity(part.id, at), section_pos))
  }
  let table = self.used
  self.rational(arrangement.duration, at)
  let count = self.reserve(1, at)
  self.words[count] = arrangement.occurrences.length()
  // The scheduler compares by occurrence ID, but dispatches in source order.
  let order = Array::makei(arrangement.occurrences.length(), i => i)
  order.sort_by((a, b) => {
    arrangement.occurrences[a].id.compare(arrangement.occurrences[b].id)
  })
  let index = self.reserve(order.length(), at)
  for i, row in order {
    self.words[index + i] = row
  }
  for i, part in arrangement.occurrences {
    let row = self.reserve(2, at)
    self.words[row] = labels[i].0
    self.words[row + 1] = labels[i].1
    self.rational(part.start, at)
    self.rational(part.ends_at, at)
  }
  (table, ReadOnlyArray::from_array(part_origins))
}

///|
fn ScoreWriter::write_header(
  self : ScoreWriter,
  info : ScoreInfo,
  at : Int32,
  live~ : Bool = true,
) -> Unit raise SourceProblem {
  if live {
    ignore(info.admit_parts())
  }
  let header = self.reserve(2, at)
  self.words[header] = @build.encode_tempo(info.bpm) catch {
    error => raise Mistake(0, error.message())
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
    self.pair(value.reinterpret_as_int64(), at)
  }
  ignore(self.reserve(2, at))
}

///|
/// What `write_header` and the layout say of a score that was compiled in another instance,
/// which is what a player needs. Its outline, its warnings and what is known of its text
/// are left there, so these are empty.
#internal(two_instances)
pub fn ScoreInfo::of_output(
  output : @compiled.Output,
  samples : Array[@palette.Sample],
) -> ScoreInfo {
  let (program, _, _) = @compiled.unpack(output)
  let setting = index => @build.written_setting(program, index)
  {
    layout: match @build.song_duration(program) {
      Some(duration) =>
        Song(duration, repeat=@build.finite_end(program) is None)
      None => Loop
    },
    bpm: @build.tempo(program).bpm(),
    delay: {
      left_beats: setting(0),
      right_beats: setting(1),
      feedback: setting(2),
      damping: setting(3),
    },
    master: { drive: setting(4), compression: setting(5), },
    outline: [],
    sources: Composed(samples),
    warnings: [],
  }
}

///|
priv struct ProjectedScore {
  music : MusicGraph?
  member_origins : ReadOnlyArray[ReadOnlyArray[MemberOrigin]]
  effects : @compiled.WrittenEffects
}

///|
fn ScoreWriter::project_loop(
  self : ScoreWriter,
  root : WrittenNode,
  at : Int32,
  live~ : Bool = true,
) -> ProjectedScore raise SourceProblem {
  let music : MusicGraph = { nodes: [], whole: Map([]), members: [], }
  self.words[@build.HEADER_KIND] = @build.KIND_PATTERN
  let effects = EffectTable()
  let (material, origins) = self.write_material(
    root,
    Loop(music),
    at,
    live~,
    effects~,
  )
  self.words[@build.HEADER_BODY] = material
  {
    music: Some(music),
    member_origins: [origins],
    effects: effects.finish([0]),
  }
}

///|
/// The header links either a looping expression or a finite/repeating song.
/// It carries authored settings, never live effect state or a transport origin.
fn ScoreWriter::write_layout(
  self : ScoreWriter,
  tracked : TrackedScore,
) -> Unit raise SourceProblem {
  let written = self.write_text(tracked)
  if self.project(written).music is Some(music) {
    music.write_index(self, written.at)
  }
}

///|
fn ScoreWriter::write_text(
  self : ScoreWriter,
  tracked : TrackedScore,
  live~ : Bool = true,
) -> WrittenScore raise SourceProblem {
  let score = tracked.score
  score.construction.require_compilable()
  self.write_header(score.info, score.body_at, live~)
  let nodes = self.write_expressions(tracked)
  let body : WrittenBody = match score.body {
    Pattern(root) => Loop(nodes[root.0], score.expressions[root.0].span.start)
    Arrangement(song, repeat) =>
      Arrangement(
        collect_written_arrangement(song, repeat, section => {
          let root = section.layers()[0].content
          (nodes[root.0], score.expressions[root.0].span.start)
        }),
      )
  }
  let written : WrittenScore = { body, at: score.body_at, }
  written.check_projection_size()
  written
}

///|
fn ScoreWriter::project(
  self : ScoreWriter,
  written : WrittenScore,
  live~ : Bool = true,
) -> ProjectedScore raise SourceProblem {
  match written.body {
    Loop(root, _) => self.project_loop(root, written.at, live~)
    Arrangement(arrangement) => {
      let effects = EffectTable()
      let (table, member_origins) = self.write_arrangement(
        arrangement,
        written.at,
        effects~,
      )
      self.words[@build.HEADER_KIND] = if arrangement.repeat {
        @build.KIND_REPEATING_SONG
      } else {
        @build.KIND_SONG
      }
      self.words[@build.HEADER_BODY] = table
      {
        music: None,
        member_origins,
        effects: effects.finish(
          arrangement.occurrences.map(part => part.section_index),
        ),
      }
    }
  }
}
