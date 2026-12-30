///|
priv enum ScoreSources {
  Mini(MiniSources)
}

///|
/// Immutable authoring information produced when parsing and inspecting Mini
/// source text (outline, definitions, layers, warnings, and mix metadata).
struct ScoreInfo {
  layout : @song.ScoreLayout
  bpm : Double
  delay : @song.DelayConfig
  master : @song.MasterConfig
  outline : Array[PartOutline]
  sources : ScoreSources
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
  match self.sources {
    Mini(layers) => layers.samples()
  }
}

///|
/// How a pattern written as text goes on. `None` for a song, whose layout says it.
pub fn ScoreInfo::repeat(self : ScoreInfo) -> @pattern.Repeat? {
  guard self.layout is Loop &&
    self.sources is Mini(sources) &&
    sources.roots.get(None) is Some(root) else {
    return None
  }
  Some(root.repeat())
}

///|
fn ScoreInfo::to_song_info(self : ScoreInfo) -> @song.SongInfo {
  @song.SongInfo::from_parts(
    layout=self.layout,
    repeat=self.repeat(),
    bpm=self.bpm,
    delay=self.delay,
    master=self.master,
    samples=self.samples().to_owned(),
  )
}

///|
fn ScoreInfo::to_origin_table(self : ScoreInfo) -> @song.OriginTable {
  let definition_names : Map[Int64, String] = Map([])
  let branches : Map[(Int32, Int32), @song.BranchLabel] = Map([])
  match self.sources {
    Mini(sources) => {
      for def in sources.definitions() {
        definition_names[def.id.serial] = def.name
      }
      for stack_id, stack_branches in sources.branches {
        for i, branch in stack_branches {
          let position = TextPosition(branch.text, branch.span.start)
          branches[(stack_id.0, i + 1)] = {
            line: position.line,
            column: position.column,
            name: branch.name(),
          }
        }
      }
    }
  }
  let section_names = ReadOnlyArray::from_array(
    self.outline.map(part => part.section),
  )
  { definition_names, section_names, branches, is_text: true, }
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
fn TrackedScore::to_lowered_text(self : TrackedScore) -> @song.LoweredText {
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
  let places : Map[@score.PatternExpr, @song.PlaceSpec] = Map([])
  for expr, call in graph.places {
    let atom = origins.atoms[call.span.start]
    places[expr] = {
      atom,
      name: call.name,
      effect: call.effect,
      at: call.span.start,
      values: call.values.map(v => @song.PlaceArg::{
        tree: v.value.as_tree(),
        as_known: v.as_known,
      }),
    }
  }
  let signal_atoms : Map[
    @score.PatternExpr,
    (Int32, Int32, Int32, @identity.SourceAtomId?),
  ] = Map([])
  for expr, entry in graph.signal_spans {
    let (span_opt, sig_at) = entry
    let sig_atom = span_opt.map(span => origins.atoms[span.start])
    match span_opt {
      Some(span) =>
        signal_atoms[expr] = (span.start, span.end, sig_at, sig_atom)
      None => signal_atoms[expr] = (0, 0, sig_at, None)
    }
  }
  {
    epoch: origins.epoch.serial,
    body_at: score.body_at,
    expr_pos: graph.expr_pos,
    leaf_atoms,
    frame_atoms,
    stacks,
    ref_edges,
    places,
    signal_atoms,
    origins: score.info.to_origin_table(),
  }
}

///|
/// Resolve this frozen Mini source input and return its authoring metadata
/// without running Stage-1 playback lowering.
pub fn PlaybackInput::info(
  self : PlaybackInput,
) -> ScoreInfo raise SourceProblem {
  self.resolve().score.info
}

///|
/// Lower this frozen Mini source input into a device-independent `@song.Song`.
pub fn PlaybackInput::to_song(
  self : PlaybackInput,
) -> @song.Song raise SourceProblem {
  let tracked = self.resolve()
  let score = tracked.score
  score.construction.require_compilable()
  let text = tracked.to_lowered_text()
  let song_info = score.info.to_song_info()
  let all_exprs = ReadOnlyArray::from_iter(score.graph.nodes.values())
  match score.body {
    Pattern(root) =>
      @song.from_lowered_pattern(
        score.graph.nodes[root.0],
        score.expressions[root.0].span.start,
        all_exprs,
        text,
        song_info,
        self.catalog,
      ) catch {
        err => raise SourceProblem::from_song(err)
      }
    Arrangement(timeline, repeat) => {
      let expr_timeline = timeline.map(expr_id => {
        (score.graph.nodes[expr_id.0], score.expressions[expr_id.0].span.start)
      })
      @song.from_lowered_timeline(
        expr_timeline,
        repeat~,
        all_exprs,
        text,
        song_info,
        self.catalog,
      ) catch {
        err => raise SourceProblem::from_song(err)
      }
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
