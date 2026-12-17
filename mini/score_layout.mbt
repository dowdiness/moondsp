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
/// A section owns its root and rate. A part, even a resized fill, owns the
/// span. Mini sections have exactly one layer, `main` (ADR-0032).
fn ScoreWriter::write_arrangement(
  self : ScoreWriter,
  song : @song.Song[ExprId],
  nodes : Map[Int32, WrittenNode],
  at : Int32,
) -> Int32 raise SourceProblem {
  let parts = song.occurrences()
  let sections : Map[String, Int32] = Map([])
  let labels : Array[(Int32, Int32)] = []
  for part in parts {
    let section = part.section()
    let id = section.id().value()
    if !sections.contains(id) {
      let root = section.layers()[0].content()
      let material = self.write_material(nodes[root.0], Section, at)
      let start = self.reserve(1, at)
      self.words[start] = material
      self.rational(section.rate().factor(), at)
      ignore(self.identity(id, at))
      sections[id] = start
    }
    labels.push((self.identity(part.id().value(), at), sections[id]))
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
    self.rational(part.end_(), at)
  }
  table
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
) -> Map[Int32, WrittenNode] raise SourceProblem {
  let score = tracked.score
  score.info.check_playback_layout()
  score.construction.require_lowerable()
  let at = score.body_at
  let header = self.reserve(2, at)
  self.words[header] = @build.encode_tempo(score.info.bpm) catch {
    error => raise Mistake(0, error.message())
  }
  self.words[header + 1] = 1000000
  for
    value in [
      score.info.delay.left_beats(),
      score.info.delay.right_beats(),
      score.info.delay.feedback(),
      score.info.delay.damping(),
      score.info.master.drive(),
      score.info.master.compression(),
    ] {
    self.pair(value.reinterpret_as_int64(), at)
  }
  ignore(self.reserve(2, at))
  let nodes = self.write_expressions(tracked)
  score.check_projection_size(nodes)
  nodes
}

///|
fn ScoreWriter::project_score(
  self : ScoreWriter,
  score : ResolvedScore,
  nodes : Map[Int32, WrittenNode],
) -> MusicGraph? raise SourceProblem {
  let body = 14
  let at = score.body_at
  match score.body {
    Pattern(root) => {
      let music : MusicGraph = { nodes: [], whole: Map([]), members: [], }
      self.words[body] = 0
      self.words[body + 1] = self.write_material(nodes[root.0], Loop(music), at)
      Some(music)
    }
    Arrangement(song, repeat) => {
      let table = self.write_arrangement(song, nodes, at)
      self.words[body] = if repeat { 2 } else { 1 }
      self.words[body + 1] = table
      None
    }
  }
}
