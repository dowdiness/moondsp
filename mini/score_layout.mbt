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
    if la[i].id() != lb[i].id() ||
      !physical_equal(la[i].content(), lb[i].content()) {
      return false
    }
  }
  true
}

///|
/// A section owns its root and rate. A part, even a resized fill, owns the
/// span. Sections with the same emitted body are emitted once and shared.
fn[C] ScoreWriter::write_arrangement_with(
  self : ScoreWriter,
  song : @song.Song[C],
  emit_section : (@song.Section[C]) -> WrittenNode raise SourceProblem,
  on_occurrence : (WrittenNode) -> Unit raise SourceProblem,
  at : Int32,
) -> Int32 raise SourceProblem {
  let parts = song.occurrences()
  let sections : Array[(@song.Section[C], Int32, WrittenNode)] = []
  let labels : Array[(Int32, Int32)] = []
  for part in parts {
    let section = part.section()
    let id = section.id().value()
    let (section_pos, root) = match
      sections.search_by(entry => same_section_body(entry.0, section)) {
      Some(idx) => {
        let (_, pos, root) = sections[idx]
        (pos, root)
      }
      None => {
        let root = emit_section(section)
        let material = self.write_material(root, Section, at)
        let start = self.reserve(1, at)
        self.words[start] = material
        self.rational(section.rate().factor(), at)
        ignore(self.identity(id, at))
        sections.push((section, start, root))
        (start, root)
      }
    }
    on_occurrence(root)
    labels.push((self.identity(part.id().value(), at), section_pos))
  }
  let table = self.used
  self.rational(song.duration(), at)
  let count = self.reserve(1, at)
  self.words[count] = parts.length()
  // The scheduler compares by occurrence ID, but dispatches in source order.
  let order = Array::makei(parts.length(), i => i)
  order.sort_by((a, b) => parts[a].id().value().compare(parts[b].id().value()))
  let index = self.reserve(order.length(), at)
  for i, row in order {
    self.words[index + i] = row
  }
  for i, part in parts {
    let row = self.reserve(2, at)
    self.words[row] = labels[i].0
    self.words[row + 1] = labels[i].1
    self.rational(part.start(), at)
    self.rational(part.ends_at(), at)
  }
  table
}

///|
fn ScoreWriter::write_header(
  self : ScoreWriter,
  info : ScoreInfo,
  at : Int32,
  live~ : Bool = true,
) -> Unit raise SourceProblem {
  if live {
    info.check_playback_layout()
  }
  let header = self.reserve(2, at)
  self.words[header] = @build.encode_tempo(info.bpm) catch {
    error => raise Mistake(0, error.message())
  }
  self.words[header + 1] = 1000000
  for
    value in [
      info.delay.left_beats(),
      info.delay.right_beats(),
      info.delay.feedback(),
      info.delay.damping(),
      info.master.drive(),
      info.master.compression(),
    ] {
    self.pair(value.reinterpret_as_int64(), at)
  }
  ignore(self.reserve(2, at))
}

///|
fn ScoreWriter::project_loop(
  self : ScoreWriter,
  root : WrittenNode,
  at : Int32,
  live~ : Bool = true,
) -> MusicGraph raise SourceProblem {
  let body = 14
  let music : MusicGraph = { nodes: [], whole: Map([]), members: [], }
  self.words[body] = 0
  self.words[body + 1] = self.write_material(root, Loop(music), at, live~)
  music
}

///|
fn[C] ScoreWriter::project_arrangement_with(
  self : ScoreWriter,
  song : @song.Song[C],
  repeat : Bool,
  emit_section : (@song.Section[C]) -> WrittenNode raise SourceProblem,
  on_occurrence : (WrittenNode) -> Unit raise SourceProblem,
  at : Int32,
) -> Unit raise SourceProblem {
  let body = 14
  let table = self.write_arrangement_with(song, emit_section, on_occurrence, at)
  self.words[body] = if repeat { 2 } else { 1 }
  self.words[body + 1] = table
}

///|
/// The header links either a looping expression or a finite/repeating song.
/// It carries authored settings, never live effect state or a transport origin.
fn ScoreWriter::write_layout(
  self : ScoreWriter,
  tracked : TrackedScore,
) -> Unit raise SourceProblem {
  let nodes = self.write_body(tracked)
  if self.project_score(tracked.score, nodes) is Some(music) {
    music.write_index(self, tracked.score.body_at)
  }
}

///|
fn ScoreWriter::write_body(
  self : ScoreWriter,
  tracked : TrackedScore,
  live~ : Bool = true,
) -> Map[Int32, WrittenNode] raise SourceProblem {
  let score = tracked.score
  score.construction.require_lowerable()
  self.write_header(score.info, score.body_at, live~)
  let nodes = self.write_expressions(tracked)
  score.check_projection_size(nodes)
  nodes
}

///|
fn ScoreWriter::project_score(
  self : ScoreWriter,
  score : ResolvedScore,
  nodes : Map[Int32, WrittenNode],
  live~ : Bool = true,
) -> MusicGraph? raise SourceProblem {
  let at = score.body_at
  match score.body {
    Pattern(root) => Some(self.project_loop(nodes[root.0], at, live~))
    Arrangement(song, repeat) => {
      self.project_arrangement_with(
        song,
        repeat,
        section => nodes[section.layers()[0].content().0],
        _ => (),
        at,
      )
      None
    }
  }
}
