///|
/// Immutable lowered roots and source positions of a resolved Mini score,
/// with no parser state or mutable caches.
priv struct MiniSources {
  /// The whole source.
  text : String
  lines : TextLines
  catalog : @palette.Catalog
  /// Where the author wrote what sounds, for finding the line of an onset.
  origins : SourceMap?
  /// What the pattern or each section plays. A text sets no rate for a section.
  roots : Map[String?, ExprId]
  expressions : ReadOnlyArray[ResolvedMiniExpr]
  /// What each played expression is lowered to.
  nodes : Map[Int32, @score.PatternExpr]
  /// The code of each chord progression, with its voicing methods.
  harmonies : Map[ExprId, MiniSpan]
  /// Where each `let` has its name.
  names : Map[String, Int32]
  /// A pattern as the branches it is written in, or as one. Empty for a song.
  pattern : Array[Branch]
  /// The branches of the outermost stack of the pattern, or of each section.
  branches : Map[ExprId, Array[Branch]]
  /// The expression that each stack is written as.
  stacks : Map[@score.PatternExpr, WrittenStack]
  leaf_pos : Map[@score.PatternExpr, Int32]
  voice_pos : Map[@score.PatternExpr, Array[Int32]]
}

///|
fn MiniSources::MiniSources(
  catalog : @palette.Catalog,
  origins : SourceMap?,
  parser : Parser,
  graph : LoweredGraph,
  body : PlayBody[ExprId],
  outline : Array[PartOutline],
) -> MiniSources {
  let roots : Map[String?, ExprId] = Map([])
  let branches : Map[ExprId, Array[Branch]] = Map([])
  fn written_in(root : ExprId) -> Array[Branch] {
    match outermost_stack(parser.expressions, root) {
      Some((stack, children)) =>
        branches.get_or_init(stack, () => {
          children.map(child => parser.branch(child))
        })
      None => [parser.branch(root)]
    }
  }

  let pattern = match body {
    Pattern(id) => {
      roots[None] = id
      written_in(id)
    }
    Arrangement(song, _) => {
      for i, part in song.occurrences() {
        // Each Mini section has one root, including all its stacked layers.
        let id = part.section.layers()[0].content
        let section = Some(outline[i].section)
        if !roots.contains(section) {
          roots[section] = id
          ignore(written_in(id))
        }
      }
      []
    }
  }
  let leaf_pos : Map[@score.PatternExpr, Int32] = Map([])
  for expr, span in graph.leaf_spans {
    leaf_pos[expr] = span.start
  }
  {
    text: parser.input,
    lines: TextLines(parser.input),
    catalog,
    origins,
    roots,
    expressions: ReadOnlyArray::from_array(parser.expressions),
    nodes: graph.nodes,
    harmonies: parser.harmonies,
    names: parser.bindings.map((_, binding) => binding.name_span.start),
    pattern,
    branches,
    stacks: graph.stacks,
    leaf_pos,
    voice_pos: graph.voice_spans,
  }
}

///|
fn MiniSources::definitions(self : MiniSources) -> ArrayView[LiveDefinition] {
  match self.origins {
    Some(origins) => origins.definitions[:]
    None => []
  }
}

///|
/// One branch of a stack that an author wrote, such as a `$:` line.
priv struct Branch {
  span : MiniSpan
  /// The `let` that it names and nothing else.
  definition : String?
}

///|
/// The start of its code.
fn MiniSources::branch_name(self : MiniSources, branch : Branch) -> String {
  excerpt(self.text[branch.span.start:branch.span.end])
}

///|
/// The outermost stack that an author wrote around all that `root` plays, and
/// its branches.
fn outermost_stack(
  expressions : Array[ResolvedMiniExpr],
  root : ExprId,
) -> (ExprId, Array[ExprId])? {
  let found : Map[ExprId, ExprId?] = Map([])
  fn find(id : ExprId) -> ExprId? {
    found.get_or_init(id, () => {
      let { node, dot, .. } = expressions[id.0]
      match node {
        Stack([only], ..) => find(only)
        // `.off` and `.superimpose` stack a sound on itself, in one place.
        Stack([_, ..], ..) if dot is None => Some(id)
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
          | Slice(_, _)
          | Struct(_)
          | Effect(_),
        ) => find(child)
        Stack(_)
        | Cat(_)
        | Sounds(_)
        | Notes(_, ..)
        | Chords(_)
        | Silence
        | Reference(_) => None
      }
    })
  }
  guard find(root) is Some(id) && expressions[id.0].node is Stack(branches, ..) else {
    return None
  }
  Some((id, branches))
}

///|
/// The code of an expression, as a branch.
fn Parser::branch(self : Parser, id : ExprId) -> Branch {
  let { span: named, node, .. } = self.expressions[id.0]
  let span = self.harmonies.get(id).unwrap_or(named)
  let definition = match node {
    Reference(name, _) if span.end == named.end => Some(name)
    _ => None
  }
  { span, definition, }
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
/// The `let` called `name`.
fn MiniSources::layer_source(
  self : MiniSources,
  name : String,
  section? : String,
) -> @song.BudgetSource {
  let line = self.names.get(name).map(at => self.lines.position(at).line)
  Layer(section~, name~, line~)
}

///|
/// Branch `index`, from 1, of the stack written as `stack`. A stack inside a
/// branch, a sequence or a notation has no name of its own.
fn MiniSources::branch_source(
  self : MiniSources,
  stack : ExprId?,
  index : Int32,
  section? : String,
) -> @song.BudgetSource? {
  guard stack.bind(id => self.branches.get(id)) is Some(branches) else {
    return None
  }
  let branch = branches[index - 1]
  let position = self.lines.position(branch.span.start)
  Some(
    Branch(
      section~,
      line=position.line,
      column=position.column,
      name=self.branch_name(branch),
    ),
  )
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
/// line, with the `let`s it uses. So layers overlap. The one without a place
/// holds a song's notes outside every `let`.
struct ScoreLayer {
  scope : LayerScope
  /// The name of a `let` or the code of a branch, cut to fit in a table.
  name : String
  uses : Set[String?]
  code : Array[CodePiece]
}

///|
/// A piece of code, which is the name of a used `let` or what is between two.
priv struct CodePiece {
  text : String
  is_let : Bool
}

///|
pub fn ScoreLayer::name(self : ScoreLayer) -> String {
  self.name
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
/// Its code, that of a `let` without its name, as `rename` calls the `let`s it uses.
/// Comments and the space between words are left out. It is empty for the notes of a song
/// outside every `let`.
pub fn ScoreLayer::code(
  self : ScoreLayer,
  rename~ : (String) -> String,
) -> String {
  self.code
  .map(piece => if piece.is_let { rename(piece.text) } else { piece.text })
  .join("")
}

///|
/// The name of the `let` that it is.
pub fn ScoreLayer::definition(self : ScoreLayer) -> String? {
  match self.scope {
    Definition({ name, .. }) => Some(name)
    Branch(_) | Rest => None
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
        if definition(i) == id.serial {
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
  [
    for def in self.sources.definitions() => (def.id.serial, def.name)
  ]
}

///|
/// The used `let`s and the branches of a pattern in source order, then the notes
/// of a song outside every `let`, if it has any. Together they hold every note.
pub fn ScoreInfo::layers(self : ScoreInfo) -> Array[ScoreLayer] {
  let sources = self.sources
  let uses : Map[String, Set[String?]] = Map([])
  let inline_uses : Set[String?] = Set([])
  let sites : Map[String, Int32] = Map([])
  for section, id in sources.roots {
    let root = sources.nodes[id.0]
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
        Play(_) | Chord(_, _) => if inline { inline_uses.insert(section) }
        _ => expr.each_child(child => pending.push((child, inline)))
      }
    }
  }
  let layers : Array[ScoreLayer] = [
    for d in sources.definitions() if uses.get(d.name) is Some(used) => {
      {
        scope: Definition(d),
        name: excerpt(d.name[:]),
        uses: used,
        code: sources.pieces(sources.body(d)),
      }
    }
  ]
  if sources.origins is Some(origins) {
    for branch in sources.pattern {
      // The only use of a `let`, as a branch of its own, is that `let`.
      if branch.definition is Some(name) && sites.get(name) == Some(1) {
        continue
      }
      layers.push({
        scope: Branch(branch, origins.serials_in(branch.span)),
        name: sources.branch_name(branch),
        uses: Set([None]),
        code: sources.pieces(branch.span),
      })
    }
  }
  layers.sort_by_key(layer => layer.at().unwrap())
  // The branches of a pattern hold all its notes.
  if self.layout is Song(_) && !inline_uses.is_empty() {
    layers.push({ scope: Rest, name: "(rest)", uses: inline_uses, code: [], })
  }
  layers
}

///|
/// What is written between the `=` of a `let` and its end.
fn MiniSources::body(
  self : MiniSources,
  definition : LiveDefinition,
) -> MiniSpan {
  let end = definition.visible_after - 1
  guard! self.text[definition.span.end:end].find("=") is Some(equals)
  { start: definition.span.end + equals + 1, end, }
}

///|
fn MiniSources::pieces(self : MiniSources, span : MiniSpan) -> Array[CodePiece] {
  let names = match self.origins {
    Some(origins) => origins.references.filter(r => span.contains(r.span))
    None => []
  }
  names.sort_by_key(r => r.span.start)
  let pieces = []
  let end = for name in names; at = span.start {
    pieces.push({
      text: essential(self.text[at:name.span.start]),
      is_let: false,
    })
    pieces.push({ text: name.name, is_let: true, })
    continue name.span.end
  } nobreak {
    at
  }
  pieces.push({ text: essential(self.text[end:span.end]), is_let: false, })
  pieces
}

///|
/// `code` without its comments and the space outside quotes.
fn essential(code : StringView) -> String {
  let kept = StringBuilder()
  for rest = code {
    lexmatch rest {
      (re"^\"[^\"]*\"" as notation, after=next) => {
        kept.write_view(notation)
        continue next
      }
      (re"^([ \t\r\n]+|//[^\n]*|/\*([^*]|\*+[^*/])*\*+/)", after=next) =>
        continue next
      (re"^." as char, after=next) => {
        kept.write_char(char)
        continue next
      }
      _ => break
    }
  }
  kept.to_string()
}

///|
/// The atoms and references written inside `span`.
fn SourceMap::serials_in(self : SourceMap, span : MiniSpan) -> Set[Int64] {
  Set(
    [
      ..self
      .read_atoms()
      .filter(a => span.contains(a.span))
      .map(a => a.id.serial),
      ..self.references
      .iter()
      .filter(r => span.contains(r.span))
      .map(r => r.id.serial),
    ],
  )
}

///|
/// Evaluate heard samples through `@score.PatternExpr::each_heard_sample_at`
/// (shared with `PreparedScore::from_pattern` / `from_song`), ordered by
/// earliest audible source position.
fn MiniSources::samples(self : MiniSources) -> ArrayView[@palette.Sample] {
  let first_at : Map[Int32, Int32] = Map([])
  let heard : Array[@palette.Sound] = []
  for _, id in self.roots {
    self.nodes[id.0].each_heard_sample_at(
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
  heard.map(sound => {
    match self.catalog.sample(sound) {
      Some(sample) => sample
      None => abort("a validated score names only the samples of its catalog")
    }
  })[:]
}
