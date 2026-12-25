///|
/// Immutable lowered roots and source positions of a resolved Mini score,
/// with no parser state or mutable caches.
priv struct MiniSources {
  catalog : @sound.Catalog
  definitions : ArrayView[LiveDefinition]
  /// Where the author wrote what sounds, for finding the line of an onset.
  origins : SourceMap?
  lines : ArrayView[(TopLine, @score.PatternExpr)]
  text : String
  roots : Map[String?, @score.PatternExpr]
  leaf_pos : Map[@score.PatternExpr, Int32]
  voice_pos : Map[@score.PatternExpr, Array[Int32]]
}

///|
fn MiniSources::MiniSources(
  catalog : @sound.Catalog,
  origins : SourceMap?,
  lines : Array[TopLine],
  text : String,
  graph : LoweredGraph,
  body : PlayBody[ExprId],
  outline : Array[PartOutline],
) -> MiniSources {
  let roots : Map[String?, @score.PatternExpr] = Map([])
  match body {
    Pattern(id) => roots[None] = graph.nodes[id.0]
    Arrangement(song, _) =>
      for i, part in song.occurrences() {
        // Each Mini section has one root, including all its stacked layers.
        let id = part.section().layers()[0].content()
        roots[Some(outline[i].section)] = graph.nodes[id.0]
      }
  }
  let leaf_pos : Map[@score.PatternExpr, Int32] = Map([])
  for expr, span in graph.leaf_spans {
    leaf_pos[expr] = span.start
  }
  {
    catalog,
    definitions: origins.map(o => o.definitions[:]).unwrap_or([]),
    origins,
    lines: lines.map(line => (line, graph.nodes[line.root.0]))[:],
    text,
    roots,
    leaf_pos,
    voice_pos: graph.voice_spans,
  }
}

///|
/// The code on one line of a pattern, after any `$:`.
priv struct TopLine {
  root : ExprId
  span : MiniSpan
}

///|
/// The number of the line that `at` falls in.
fn line_number(input : String, at : Int32) -> Int32 {
  input[:at].iter().filter(c => c == '\n').count() + 1
}

///|
priv enum LayerScope {
  Definition(LiveDefinition)
  /// The code, and the serials of what is written in it.
  Line(MiniSpan, code~ : String, Set[Int64])
  Rest
}

///|
/// A part of the score that the author can hear and change on its own: a used
/// `let`, wherever it is used, or a line of a pattern, with the `let`s it uses.
/// So layers overlap. The one without a place holds a song's notes outside
/// every `let`.
pub struct ScoreLayer {
  priv scope : LayerScope
  priv uses : Set[String?]
}

///|
/// The name of a `let`, or the code of a line.
pub fn ScoreLayer::name(self : ScoreLayer) -> String {
  match self.scope {
    Definition(definition) => definition.name
    Line(_, code~, _) => code
    Rest => "(rest)"
  }
}

///|
/// Where it is written, a UTF-16 offset.
pub fn ScoreLayer::at(self : ScoreLayer) -> Int32? {
  match self.scope {
    Definition(definition) => Some(definition.span.start)
    Line(span, code=_, _) => Some(span.start)
    Rest => None
  }
}

///|
/// Whether a note belongs to the layer. `definitions` are the serials of the
/// `let`s around it, and `outermost` of the reference or atom written in the
/// body of the score.
pub fn ScoreLayer::encloses(
  self : ScoreLayer,
  outermost~ : Int64,
  depth~ : Int32,
  definition : (Int32) -> Int64,
) -> Bool {
  match self.scope {
    Rest => depth == 0
    Line(_, code=_, serials) => serials.contains(outermost)
    Definition({ id, .. }) =>
      for i in 0..<depth {
        if definition(i) == id.serial() {
          break true
        }
      } nobreak {
        false
      }
  }
}

///|
/// Whether the named section, or the pattern, uses the layer, sounding or not.
pub fn ScoreLayer::used_in(self : ScoreLayer, section? : String) -> Bool {
  self.uses.contains(section)
}

///|
/// `(serial, name)` pairs for every `let` definition in this score, in source order.
pub fn ScoreInfo::definitions(self : ScoreInfo) -> Array[(Int64, String)] {
  match self.sources {
    Mini(sources) =>
      [
        for def in sources.definitions => (def.id.serial(), def.name)
      ]
    Composed(_) => []
  }
}

///|
/// The used `let`s and the lines of a pattern in source order, then the notes
/// of a song outside every `let`, if it has any. Together they hold every note.
pub fn ScoreInfo::layers(self : ScoreInfo) -> Array[ScoreLayer] {
  guard self.sources is Mini(sources) else { return [] }
  let uses : Map[String, Set[String?]] = Map([])
  let inline_uses : Set[String?] = Set([])
  let sites : Map[String, Int32] = Map([])
  for section, root in sources.roots {
    let seen : Set[(@score.PatternExpr, Bool)] = Set([])
    let pending = [(root, true)]
    while pending.pop() is Some((expr, inline)) {
      guard seen.insert_and_check((expr, inline)) else { continue }
      match expr.kind {
        Reference(_, child, label=Some(name)) => {
          ignore(
            uses.get_or_init(name, () => Set([])).insert_and_check(section),
          )
          sites.update(name, count => Some(count.unwrap_or(0) + 1))
          pending.push((child, false))
        }
        Reference(_, child, label=None) => pending.push((child, inline))
        Play(_) | Chord(_, _) => if inline { inline_uses.insert(section) }
        Combine(structure) =>
          structure.each_child(child => pending.push((child, inline)))
        Jux(base, changed) => {
          pending.push((base, inline))
          pending.push((changed, inline))
        }
        Instruments(base, _)
        | Slice(base, _, _)
        | SetControl(base, _, _)
        | ModulateControl(base, _, _) => pending.push((base, inline))
      }
    }
  }
  let layers : Array[ScoreLayer] = [
    for d in sources.definitions if uses.get(d.name) is Some(used) => {
      { scope: Definition(d), uses: used, }
    }
  ]
  if sources.origins is Some(origins) {
    for line in sources.lines {
      let ({ span, .. }, expr) = line
      // The only use of a `let`, on a line of its own, is that `let`.
      if expr.kind is Reference(_, _, label=Some(name)) &&
        sites.get(name) == Some(1) {
        continue
      }
      let code = sources.text[span.start:span.end].to_owned()
      let scope = LayerScope::Line(span, code~, origins.serials_in(span))
      layers.push({ scope, uses: Set([None]), })
    }
  }
  layers.sort_by_key(layer => layer.at().unwrap())
  // The lines of a pattern hold all its notes.
  if self.layout is Song(_) && !inline_uses.is_empty() {
    layers.push({ scope: Rest, uses: inline_uses, })
  }
  layers
}

///|
/// The atoms and references written inside `span`.
fn SourceMap::serials_in(self : SourceMap, span : MiniSpan) -> Set[Int64] {
  let within = (inner : MiniSpan) => {
    inner.start >= span.start && inner.end <= span.end
  }
  Set(
    [
      ..self.atoms.iter().filter(a => within(a.span)).map(a => a.id.serial()),
      ..self.references
      .iter()
      .filter(r => within(r.span))
      .map(r => r.id.serial()),
    ],
  )
}

///|
/// Name the branches of a pattern of several lines by their lines.
fn BudgetUse::by_line(self : BudgetUse, info : ScoreInfo) -> BudgetUse {
  guard info.sources is Mini({ lines, text, .. }) && lines.length() > 1 else {
    return self
  }
  let heaviest = self.heaviest.map(share => {
    match share.source {
      StackBranch(section=None, index~) if index <= lines.length() =>
        BudgetShare(
          source=Line(line_number(text, lines[index - 1].0.span.start)),
          usage=share.usage,
        )
      _ => share
    }
  })
  { ..self, heaviest, }
}

///|
/// Evaluate heard samples through `@score.PatternExpr::each_heard_sample_at`
/// (shared with `PreparedScore::from_pattern` / `from_song`), ordered by
/// earliest audible source position.
fn MiniSources::samples(self : MiniSources) -> ArrayView[@sound.Sample] {
  let first_at : Map[Int32, Int32] = Map([])
  let heard : Array[@sound.Sound] = []
  for _, root in self.roots {
    root.each_heard_sample_at(
      expr_pos=expr => self.leaf_pos.get(expr).unwrap_or(0),
      voice_pos=expr => {
        match self.voice_pos.get(expr) {
          Some(positions) => positions[:]
          None => []
        }
      },
      (sound, pos) => {
        match first_at.get(sound.slot) {
          Some(prev) if prev <= pos => ()
          Some(_) => first_at[sound.slot] = pos
          None => {
            first_at[sound.slot] = pos
            heard.push(sound)
          }
        }
      },
    )
  }
  heard.sort_by((a, b) => {
    let pos_a = first_at.get(a.slot).unwrap_or(0)
    let pos_b = first_at.get(b.slot).unwrap_or(0)
    match pos_a.compare(pos_b) {
      0 => a.slot.compare(b.slot)
      other => other
    }
  })
  heard.map(sound => own_sample(self.catalog, sound))[:]
}
