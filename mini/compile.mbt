///|
/// Immutable authoring information produced when parsing and inspecting Mini
/// source text (outline, definitions, layers, warnings, and mix metadata).
struct ScoreInfo {
  layout : @song.ScoreLayout
  bpm : Double
  delay : @song.DelayConfig
  master : @song.MasterConfig
  outline : Array[PartOutline]
  sources : MiniSources
  warnings : Array[SourceWarning]
}

///|
pub fn ScoreInfo::layout(self : ScoreInfo) -> @song.ScoreLayout {
  self.layout
}

///|
pub fn ScoreInfo::end(self : ScoreInfo) -> @time.Rational? {
  match self.layout {
    Song(duration, repeat=false) => Some(duration)
    _ => None
  }
}

///|
pub fn ScoreInfo::bpm(self : ScoreInfo) -> Double {
  self.bpm
}

///|
pub fn ScoreInfo::delay(self : ScoreInfo) -> @song.DelayConfig {
  self.delay
}

///|
pub fn ScoreInfo::master(self : ScoreInfo) -> @song.MasterConfig {
  self.master
}

///|
/// Declaration order followed by generated fills, as in the compiled layout.
pub fn ScoreInfo::outline(self : ScoreInfo) -> ArrayView[PartOutline] {
  self.outline[:]
}

///|
pub fn ScoreInfo::warnings(self : ScoreInfo) -> ArrayView[SourceWarning] {
  self.warnings[:]
}

///|
/// Distinct waveforms in source order.
pub fn ScoreInfo::samples(self : ScoreInfo) -> ArrayView[@palette.Sample] {
  self.sources.samples()
}

///|
/// How a pattern written as text goes on. `None` for a song, whose layout says it.
pub fn ScoreInfo::repeat(self : ScoreInfo) -> @pattern.Repeat? {
  guard self.layout is Loop && self.sources.roots.get(None) is Some(id) else {
    return None
  }
  Some(self.sources.nodes[id.0].repeat())
}

///|
fn ScoreInfo::to_song_info(self : ScoreInfo) -> @song.SongInfo {
  @song.SongInfo::from_parts(
    layout=self.layout,
    repeat=self.repeat(),
    bpm=self.bpm,
    delay=self.delay,
    master=self.master,
    samples=ReadOnlyArray::from_iter(self.samples().iter()),
  )
}

///|
fn ScoreInfo::to_origin_table(self : ScoreInfo) -> @song.OriginTable {
  let definitions : Map[Int64, @song.DefinitionLabel] = Map([])
  let branches : Map[@song.BranchKey, @song.BranchLabel] = Map([])
  for def in self.sources.definitions() {
    let line = self.sources.names
      .get(def.name)
      .map(at => TextPosition(self.sources.text, at).line)
    definitions[def.id.serial] = { name: def.name, line, }
  }
  for stack_id, stack_branches in self.sources.branches {
    for i, branch in stack_branches {
      let position = TextPosition(self.sources.text, branch.span.start)
      branches[{ stack_id: stack_id.0, branch_index: i + 1, }] = {
        line: position.line,
        column: position.column,
        name: self.sources.branch_name(branch),
      }
    }
  }
  let section_names = ReadOnlyArray::from_array(
    self.outline.map(part => part.section),
  )
  Text(definitions~, section_names~, branches~, cost_steps=(
    budget,
    usage,
    width,
    active,
  ) => self.cost_steps(budget, usage, width, active))
}

///|
priv struct TrackedScore {
  score : ResolvedScore
  origins : ScoreOrigins
}

///|
fn PlaybackInput::resolve(
  self : PlaybackInput,
) -> TrackedScore raise SourceProblem {
  let score = resolve_score(
    self.input,
    origins=self.sources,
    catalog=self.catalog,
  )
  { score, origins: self.sources.resolve_origins(score.expressions), }
}

///|
fn TrackedScore::to_source_map(self : TrackedScore) -> @song.SourceMap {
  let { score, origins, } = self
  let graph = score.graph
  let leaf_atoms : Map[@score.PatternExpr, @identity.SourceAtomId] = Map([])
  for expr, span in graph.leaf_spans {
    leaf_atoms[expr] = origins.atoms[span.start]
  }
  let frame_atoms : Map[@score.PatternExpr, @identity.SourceFrameId] = Map([])
  for expr, span in graph.frame_spans {
    frame_atoms[expr] = origins.frames[span.start]
  }
  let stacks : Map[@score.PatternExpr, @song.WrittenStack] = Map([])
  for expr, ws in graph.stacks {
    stacks[expr] = {
      id: ws.id.0,
      sides: match ws.sides {
        Apart => @song.StackSides::Apart
        Joined => @song.StackSides::Joined
      },
    }
  }
  let ref_edges : Map[@score.PatternExpr, @song.ReferenceOrigin] = Map([])
  for expr, span in graph.ref_spans {
    ref_edges[expr] = origins.references[span.start]
  }
  let effects : Map[@score.PatternExpr, @song.PlacedEffect] = Map([])
  for expr, call in graph.places {
    let atom = origins.atoms[call.span.start]
    effects[expr] = {
      atom,
      name: call.name,
      effect: call.effect,
      at: call.span.start,
      values: call.values.map(v => @song.EffectArg::{
        tree: v.value.as_tree(),
        as_known: v.as_known,
      }),
    }
  }
  let signals : Map[@score.PatternExpr, @song.SignalOrigin] = Map([])
  for expr, entry in graph.signal_spans {
    let (span_opt, at) = entry
    let atom = span_opt.map(span => origins.atoms[span.start])
    signals[expr] = { at, atom, }
  }
  {
    epoch: origins.epoch.serial,
    body_at: score.body_at,
    expr_pos: graph.expr_pos,
    leaf_atoms,
    frame_atoms,
    stacks,
    ref_edges,
    effects,
    signals,
    origins: score.info.to_origin_table(),
  }
}

///|
/// Resolve this frozen Mini source input and return its authoring metadata
/// without running Stage-1 playback lowering.
pub fn PlaybackInput::info(
  self : PlaybackInput,
) -> ScoreInfo raise SourceProblem {
  resolve_score(self.input, origins=self.sources, catalog=self.catalog).info
}

///|
/// Lower this frozen Mini source input into a device-independent `@song.Song`.
pub fn PlaybackInput::to_song(
  self : PlaybackInput,
) -> @song.Song raise SourceProblem {
  let tracked = self.resolve()
  let score = tracked.score
  score.construction.require_compilable()
  let source = tracked.to_source_map()
  let info = score.info.to_song_info()
  let all_exprs = ReadOnlyArray::from_iter(score.graph.nodes.values())
  let locate = (id : ExprId) => @song.LocatedExpr::{
    expr: score.graph.nodes[id.0],
    at: score.expressions[id.0].span.start,
  }
  match score.body {
    Pattern(root) =>
      @song.from_source_pattern(
        locate(root),
        all_exprs,
        source,
        info~,
        catalog=self.catalog,
      ) catch {
        err => raise SourceProblem::from_song(err)
      }
    Arrangement(timeline, repeat) =>
      @song.from_source_timeline(
        timeline.map(locate),
        repeat~,
        all_exprs,
        source,
        info~,
        catalog=self.catalog,
      ) catch {
        err => raise SourceProblem::from_song(err)
      }
  }
}

///|
/// Parse and lower Mini source text into a device-independent `@song.Song`.
pub fn compile(
  text : String,
  catalog~ : @palette.Catalog = @palette.Catalog::standard(),
) -> @song.Song raise SourceProblem {
  let input = PlaybackInput::text(text, catalog~) catch {
    err => raise Mistake(0, "\{Repr(err)}")
  }
  input.to_song()
}
