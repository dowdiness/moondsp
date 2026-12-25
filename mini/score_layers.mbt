///|
/// Immutable lowered roots and source positions of a resolved Mini score,
/// with no parser state or mutable caches.
priv struct MiniSources {
  catalog : @sound.Catalog
  definitions : ArrayView[LiveDefinition]
  /// Where the author wrote what sounds, for finding the line of an onset.
  origins : SourceMap?
  /// The branches of the pattern, or of each section.
  branches : Map[String?, Array[Branch]]
  roots : Map[String?, @score.PatternExpr]
  leaf_pos : Map[@score.PatternExpr, Int32]
  voice_pos : Map[@score.PatternExpr, Array[Int32]]
}

///|
fn MiniSources::MiniSources(
  catalog : @sound.Catalog,
  origins : SourceMap?,
  expressions : Array[ResolvedMiniExpr],
  text : String,
  graph : LoweredGraph,
  body : PlayBody[ExprId],
  outline : Array[PartOutline],
) -> MiniSources {
  let roots : Map[String?, @score.PatternExpr] = Map([])
  let branches : Map[String?, Array[Branch]] = Map([])
  match body {
    Pattern(id) => {
      roots[None] = graph.nodes[id.0]
      branches[None] = written_branches(expressions, id, text)
    }
    Arrangement(song, _) =>
      for i, part in song.occurrences() {
        // Each Mini section has one root, including all its stacked layers.
        let id = part.section().layers()[0].content()
        let section = Some(outline[i].section)
        roots[section] = graph.nodes[id.0]
        if !branches.contains(section) {
          branches[section] = written_branches(expressions, id, text)
        }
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
    branches,
    roots,
    leaf_pos,
    voice_pos: graph.voice_spans,
  }
}

///|
/// One branch of a stack that an author wrote, such as a `$:` line.
priv struct Branch {
  span : MiniSpan
  /// The whole source.
  text : String
  /// The `let` that it names and nothing else.
  definition : String?
}

///|
/// The start of its code.
fn Branch::name(self : Branch) -> String {
  excerpt(self.text[self.span.start:self.span.end])
}

///|
/// The number of its first line.
fn Branch::line(self : Branch) -> Int32 {
  self.text[:self.span.start].iter().filter(c => c == '\n').count() + 1
}

///|
/// The outermost stack that an author wrote around all that `root` plays.
fn outermost_stack(
  expressions : Array[ResolvedMiniExpr],
  root : ExprId,
) -> Array[ExprId]? {
  let found : Map[ExprId, ExprId?] = Map([])
  fn find(id : ExprId) -> ExprId? {
    found.get_or_init(id, () => {
      match expressions[id.0].node {
        Stack([only]) => find(only)
        // `.off` and `.superimpose` stack a sound on itself, in one place.
        Stack([first, second, ..]) if expressions[first.0].span.end <=
          expressions[second.0].span.start => Some(id)
        // Both sides play the same stack, unless one stacks it on itself.
        Apply(child, Every(_, other) | Jux(other)) => {
          let stack = find(child)
          if find(other) == stack {
            stack
          } else {
            None
          }
        }
        Instruments(child, _)
        | Apply(
          child,
          Timing(_)
          | Transpose(_)
          | Degrade(_)
          | Control(_, _)
          | Slice(_, _),
        ) => find(child)
        Stack(_) | Sounds(_) | Notes(_) | Chords(_) | Silence | Reference(_) =>
          None
      }
    })
  }
  guard find(root) is Some(id) && expressions[id.0].node is Stack(branches) else {
    return None
  }
  Some(branches)
}

///|
/// The branches of the outermost stack in `root`, or `root` itself.
fn written_branches(
  expressions : Array[ResolvedMiniExpr],
  root : ExprId,
  text : String,
) -> Array[Branch] {
  let branches = outermost_stack(expressions, root).unwrap_or([root])
  branches.map(id => {
    let { span, node, .. } = expressions[id.0]
    {
      span,
      text,
      definition: if node is Reference(name, _) {
        Some(name)
      } else {
        None
      },
    }
  })
}

///|
const EXCERPT : Int32 = 28

///|
/// The start of `code`, on one line.
fn excerpt(code : StringView) -> String {
  let text = code
    .split(" ")
    .flat_map(word => word.split("\n"))
    .flat_map(word => word.split("\t"))
    .map(word => word.trim())
    .filter(word => !word.is_empty())
    .collect()
    .join(" ")
  let chars = text.to_array()
  if chars.length() <= EXCERPT {
    text
  } else {
    "\{String::from_array(chars[:EXCERPT - 1]).trim_end()}…"
  }
}

///|
/// Branch `index`, from 1, of the stack that a cost was found in. The rest of a
/// text, such as a stack inside a sequence, has no branch of its own.
fn ScoreInfo::branch_source(
  self : ScoreInfo,
  section? : String,
  index : Int32,
) -> BudgetSource? {
  match self.sources {
    Composed(_) => Some(StackBranch(section~, index~))
    Mini(sources) =>
      match sources.branches.get(section) {
        Some(branches) if branches.length() > 1 => {
          let branch = branches[index - 1]
          Some(
            Branch(
              section~,
              at=branch.span.start,
              line=branch.line(),
              name=branch.name(),
            ),
          )
        }
        _ => section.map(name => Section(name~))
      }
  }
}

///|
priv enum LayerScope {
  Definition(LiveDefinition)
  /// With the serials of what is written in it.
  Branch(Branch, Set[Int64])
  Rest
}

///|
/// A part of the score that the author can hear and change on its own: a used
/// `let`, wherever it is used, or a branch of a pattern's stack, such as a `$:`
/// line, with the `let`s it uses. So layers overlap. The one without a place holds a song's notes outside
/// every `let`.
pub struct ScoreLayer {
  priv scope : LayerScope
  priv uses : Set[String?]
}

///|
/// The name of a `let` or the code of a branch, cut to fit in a table.
pub fn ScoreLayer::name(self : ScoreLayer) -> String {
  match self.scope {
    Definition(definition) => excerpt(definition.name[:])
    Branch(branch, _) => branch.name()
    Rest => "(rest)"
  }
}

///|
/// Where it is written, a UTF-16 offset.
pub fn ScoreLayer::at(self : ScoreLayer) -> Int32? {
  match self.scope {
    Definition(definition) => Some(definition.span.start)
    Branch(branch, _) => Some(branch.span.start)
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
    Branch(_, serials) => serials.contains(outermost)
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
/// The used `let`s and the branches of a pattern in source order, then the notes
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
  if self.layout is Loop && sources.origins is Some(origins) {
    for branch in sources.branches[None] {
      // The only use of a `let`, as a branch of its own, is that `let`.
      if branch.definition is Some(name) && sites.get(name) == Some(1) {
        continue
      }
      layers.push({
        scope: Branch(branch, origins.serials_in(branch.span)),
        uses: Set([None]),
      })
    }
  }
  layers.sort_by_key(layer => layer.at().unwrap())
  // The branches of a pattern hold all its notes.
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
