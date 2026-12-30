///|
const SCORE_WORDS : Int32 = 16384

///|
const SCORE_COMPARE_WORDS : Int32 = 32768

///|
const SCORE_ROWS : Int32 = @build.SCORE_ROWS

///|
const PLAYBACK_DEPTH_LIMIT : Int32 = @song.PLAYBACK_DEPTH_LIMIT

///|
let score_controls : ReadOnlyArray[@control.Control] = @control.Control::all()

///|
let pool_count : Int32 = 1 + @palette.standard_instruments.length()

///|
fn score_i64(w : FixedArray[Int32], at : Int32) -> Int64 {
  @build.score_i64(w, at)
}

///|
priv struct ScoreWriter {
  words : FixedArray[Int32]
  mut used : Int32
}

///|
fn ScoreWriter::pair(
  self : ScoreWriter,
  value : Int64,
  at : Int32,
) -> Unit raise SourceProblem {
  let w : @song.ScoreWriter = { words: self.words, used: self.used, }
  w.pair(value, at) catch {
    err => {
      self.used = w.used
      raise SourceProblem::from_song(err)
    }
  }
  self.used = w.used
}

///|
priv struct WrittenTestNode {
  offset : Int32
  content : @identity.ContentSeed
}

///|
fn ScoreWriter::write_expressions(
  self : ScoreWriter,
  tracked : TrackedScore,
) -> Map[Int32, WrittenTestNode] raise SourceProblem {
  let score = tracked.score
  let text = tracked.to_lowered_text()
  let keys : Array[Int32] = []
  let exprs : Array[@score.PatternExpr] = []
  for i, expr in score.graph.nodes {
    keys.push(i)
    exprs.push(expr)
  }
  let all_exprs = ReadOnlyArray::from_array(exprs)
  let w : @song.ScoreWriter = { words: self.words, used: self.used, }
  let pairs = w.write_lowered_expressions(all_exprs, text) catch {
    err => {
      self.used = w.used
      raise SourceProblem::from_song(err)
    }
  }
  self.used = w.used
  let out : Map[Int32, WrittenTestNode] = Map([])
  for idx, key in keys {
    let pair = pairs[idx]
    out[key] = WrittenTestNode::{ offset: pair.0, content: pair.1, }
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
  let text = tracked.to_lowered_text()
  let song_info = score.info.to_song_info()
  let all_exprs = ReadOnlyArray::from_iter(score.graph.nodes.values())
  let w : @song.ScoreWriter = { words: self.words, used: self.used, }
  match score.body {
    Pattern(root) =>
      w.write_lowered_pattern_layout(
        score.graph.nodes[root.0],
        score.expressions[root.0].span.start,
        all_exprs,
        text,
        song_info,
      ) catch {
        err => {
          self.used = w.used
          raise SourceProblem::from_song(err)
        }
      }
    Arrangement(timeline, repeat) => {
      let expr_timeline = timeline.map(expr_id => {
        (score.graph.nodes[expr_id.0], score.expressions[expr_id.0].span.start)
      })
      w.write_lowered_timeline_layout(
        expr_timeline,
        repeat~,
        all_exprs,
        text,
        song_info,
      ) catch {
        err => {
          self.used = w.used
          raise SourceProblem::from_song(err)
        }
      }
    }
  }
  self.used = w.used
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
  places : @compiled.Places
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
  let (program, _, places) = @compiled.unpack(output)
  {
    program,
    words: @build.words(program),
    ticks: 240000L * hz.to_int64(),
    window,
    cost: stats,
    comparison: stats.comparison,
    spendings,
    places,
  }
}

///|
const INSTRUMENT_BASE : Int32 = 1

///|
const COST_LIMIT : Int32 = @song.COST_LIMIT

///|
fn compare_member_keys(
  a : FixedArray[Int32],
  ka : Int32,
  b : FixedArray[Int32],
  kb : Int32,
) -> Int32 {
  @build.compare_member_keys(a, ka, b, kb)
}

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

///|
priv struct ScoreImage(FixedArray[Int32])

///|
priv struct MaterialOffset(Int32)

///|
fn ScoreImage::material_for_part(
  self : ScoreImage,
  part : Int32,
) -> MaterialOffset {
  let w = self.0
  let table = w[@build.HEADER_TABLE]
  if w[@build.HEADER_KIND] == @build.KIND_LOOP {
    MaterialOffset(table)
  } else {
    let count = w[table + @build.TABLE_OCCURRENCE_COUNT]
    let rows = table + 5 + count
    let section = w[rows + part * 10 + 1]
    MaterialOffset(w[section])
  }
}

///|
fn MaterialOffset::member_count(
  self : MaterialOffset,
  image : ScoreImage,
) -> Int32 {
  image.0[self.0 + 1]
}
