///|
const SCORE_WORDS : Int32 = 16384

///|
const SCORE_COMPARE_WORDS : Int32 = 32768

///|
const SCORE_ROWS : Int32 = @build.SCORE_ROWS

///|
const PLAYBACK_DEPTH_LIMIT : Int32 = @song.PLAYBACK_DEPTH_LIMIT

///|
const PLAYBACK_WORK_LIMIT : Double = @song.PLAYBACK_WORK_LIMIT

///|
let playback_magnitude_limit : Double = @build.SCORE_GROWTH.to_double()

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
fn[T] ScoreWriter::run(
  self : ScoreWriter,
  op : (@song.ScoreWriter) -> T raise @song.SongProblem,
) -> T raise SourceProblem {
  let w : @song.ScoreWriter = { words: self.words, used: self.used, }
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
  offset : Int32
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
    w.write_lowered_expressions(all_exprs, tracked.to_lowered_text())
  })
  let out : Map[Int32, WrittenTestNode] = Map([])
  for idx, key in keys {
    out[key] = { offset: pairs[idx].0, content: pairs[idx].1, }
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
  self.run(w => {
    match score.body {
      Pattern(root) =>
        w.write_lowered_pattern_layout(
          score.graph.nodes[root.0],
          score.expressions[root.0].span.start,
          all_exprs,
          text,
          song_info,
        )
      Arrangement(timeline, repeat) =>
        w.write_lowered_timeline_layout(
          timeline.map(id => {
            (score.graph.nodes[id.0], score.expressions[id.0].span.start)
          }),
          repeat~,
          all_exprs,
          text,
          song_info,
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
const COST_LIMIT : Int32 = @build.COST_LIMIT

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
