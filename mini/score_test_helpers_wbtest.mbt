///|
const SCORE_WORDS : Int32 = 16384

///|
const SCORE_COMPARE_WORDS : Int32 = 32768

///|
const NOTE_LIMIT : Int32 = @build.NOTE_LIMIT

///|
const PLAYBACK_DEPTH_LIMIT : Int32 = @song.PLAYBACK_DEPTH_LIMIT

///|
const PLAYBACK_WORK_LIMIT : Double = @song.PLAYBACK_WORK_LIMIT

///|
let playback_magnitude_limit : Double = @build.FINEST_GRID.to_double()

///|
let score_controls : ReadOnlyArray[@control.Control] = @control.Control::all()

///|
let pool_count : Int32 = 1 + @palette.standard_instruments.length()

///|
priv struct ScoreWriter {
  words : FixedArray[Int32]
  mut used : Int32
}

///|
fn ScoreWriter::image(self : ScoreWriter) -> @layout.ScoreImage {
  ScoreImage(self.words)
}

///|
/// The members of a score that is one pattern.
fn member_rows(image : @layout.ScoreImage) -> Array[@layout.MemberRow] {
  let table = @layout.PatternTable(image.body())
  Array::makei(table.member_count(image), i => table.member_row(image, i))
}

///|
fn period_of(
  image : @layout.ScoreImage,
  row : @layout.MemberRow,
) -> @time.Rational {
  @time.Rational(row.period_num(image), row.period_den(image))
}

///|
fn[T] ScoreWriter::run(
  self : ScoreWriter,
  op : (@song.ScoreWriter) -> T raise @song.SongProblem,
) -> T raise SourceProblem {
  let w = @song.ScoreWriter(self.words, used=self.used)
  let res = op(w) catch {
    err => {
      self.used = w.used
      raise SourceProblem::from_song(err)
    }
  }
  self.used = w.used
  res
}

///|
priv struct WrittenTestNode {
  node : @layout.Node
  content : @identity.ContentSeed
}

///|
fn ScoreWriter::write_expressions(
  self : ScoreWriter,
  tracked : TrackedScore,
) -> Map[Int32, WrittenTestNode] raise SourceProblem {
  let nodes = tracked.score.graph.nodes
  let keys = [ for i, _ in nodes => i ]
  let all_exprs = ReadOnlyArray::from_iter(nodes.values())
  let pairs = self.run(w => {
    w.write_source_expressions(all_exprs, tracked.to_source_map())
  })
  let out : Map[Int32, WrittenTestNode] = Map([])
  for idx, key in keys {
    out[key] = { node: pairs[idx].0, content: pairs[idx].1, }
  }
  out
}

///|
fn ScoreWriter::write_layout(
  self : ScoreWriter,
  tracked : TrackedScore,
) -> Unit raise SourceProblem {
  let score = tracked.score
  score.construction.require_compilable()
  let source = tracked.to_source_map()
  let info = score.info.to_song_info()
  let all_exprs = ReadOnlyArray::from_iter(score.graph.nodes.values())
  let locate = (id : ExprId) => @song.LocatedExpr::{
    expr: score.graph.nodes[id.0],
    at: score.expressions[id.0].span.start,
  }
  self.run(w => {
    match score.body {
      Pattern(root) =>
        w.write_source_pattern_layout(locate(root), all_exprs, source, info~)
      Arrangement(timeline, _) =>
        w.write_source_timeline_layout(
          timeline.map(locate),
          all_exprs,
          source,
          info~,
        )
    }
  })
}

///|
priv enum CompileTarget {
  LivePlayback
  OfflineExport(until~ : @time.Rational)
}

///|
priv struct CompiledScore {
  program : @build.Program
  words : FixedArray[Int32]
  ticks : Int64
  window : @pattern.QueryWindow
  cost : @song.CompileStats
  comparison : Int32
  spendings : Array[@song.Spending]
  effects : @compiled.WrittenEffects
}

///|
fn compile_song_for_test(
  song : @song.Song,
  window : @pattern.QueryWindow,
  hz : Int32,
  pools : ReadOnlyArray[@compiled.PoolProfile],
  target~ : CompileTarget = LivePlayback,
) -> CompiledScore raise SourceProblem {
  let request = @compiled.Request(window~, hz~, pools~)
  let export_until : @time.Rational? = match target {
    LivePlayback => None
    OfflineExport(until~) => Some(until)
  }
  let (output, _, spendings, stats) = song.compile_measured(
    request,
    export_until?,
  ) catch {
    err => raise SourceProblem::from_song(err)
  }
  let (program, _, effects) = @compiled.unpack(output)
  {
    program,
    words: @build.words(program),
    ticks: 240000L * hz.to_int64(),
    window,
    cost: stats,
    comparison: stats.comparison,
    spendings,
    effects,
  }
}

///|
const INSTRUMENT_BASE : Int32 = 1

///|
const COST_LIMIT : Int32 = @build.COST_LIMIT

///|
using @build {compare_member_keys}

///|
fn nearest_limits(spendings : Array[@song.Spending]) -> Array[@song.Spending] {
  @song.nearest_limits(spendings)
}

///|
fn compile_score(
  input : PlaybackInput,
  window : @pattern.QueryWindow,
  hz : Int32,
  pools : ReadOnlyArray[@compiled.PoolProfile],
) -> CompiledScore raise SourceProblem {
  compile_song_for_test(input.to_song(), window, hz, pools)
}

///|
let one_cycle : @time.Rational = @time.Rational::from_int(1)
