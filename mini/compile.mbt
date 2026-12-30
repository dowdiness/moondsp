///|
/// The layout of the source before any transport is attached.
pub enum ScoreLayout {
  Loop
  Song(@time.Rational, repeat~ : Bool)
}

///|
priv enum ScoreSources {
  Mini(MiniSources)
  Composed(Array[@palette.Sample])
}

///|
/// Immutable authoring information shared by the document checker and the
/// score compiler. Only the latter produces an executable.
struct ScoreInfo {
  layout : ScoreLayout
  bpm : Double
  delay : DelayConfig
  master : MasterConfig
  outline : Array[PartOutline]
  sources : ScoreSources
  warnings : Array[SourceWarning]
}

///|
pub fn ScoreInfo::layout(self : ScoreInfo) -> ScoreLayout {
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
pub fn ScoreInfo::delay(self : ScoreInfo) -> DelayConfig {
  self.delay
}

///|
pub fn ScoreInfo::master(self : ScoreInfo) -> MasterConfig {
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
/// Distinct waveforms in source order. Repeating phrases use the
/// instruments heard at note onsets. A varying or overly expensive
/// repetition keeps every possible choice available to the player.
pub fn ScoreInfo::samples(self : ScoreInfo) -> ArrayView[@palette.Sample] {
  match self.sources {
    Mini(layers) => layers.samples()
    Composed(samples) => samples[:]
  }
}

///|
priv enum PendingScore {
  Text(TrackedScore)
  Composed(ComposedScore)
}

///|
/// A parsed, catalog-validated score ready for inspection and compilation
/// into either a live cue or a finite offline export without re-parsing.
struct PreparedScore {
  pending : PendingScore
  catalog : @palette.Catalog
}

///|
pub fn PreparedScore::info(self : PreparedScore) -> ScoreInfo {
  match self.pending {
    Text(tracked) => tracked.score.info
    Composed(composed) => composed.info
  }
}

///|
pub fn PreparedScore::from_input(
  input : PlaybackInput,
) -> PreparedScore raise SourceProblem {
  { pending: Text(input.resolve()), catalog: input.catalog, }
}

///|
pub fn PreparedScore::from_pattern(
  pattern : @score.Pattern,
  catalog~ : @palette.Catalog = @palette.Catalog::standard(),
) -> PreparedScore raise SourceProblem {
  { pending: Composed(prepare_pattern(pattern, catalog)), catalog, }
}

///|
pub fn PreparedScore::from_song(
  song : @song.Song[@score.Pattern],
  repeat~ : Bool = false,
  catalog~ : @palette.Catalog = @palette.Catalog::standard(),
) -> PreparedScore raise SourceProblem {
  { pending: Composed(prepare_song(song, repeat, catalog)), catalog, }
}

///|
fn run_score_job(
  stage : ScoreStage,
  info : ScoreInfo,
  catalog : @palette.Catalog,
  request : @compiled.Request,
  export_until? : @time.Rational,
) -> (@compiled.Output, ScoreInfo, Array[Spending]) raise SourceProblem {
  let target : CompileTarget = match export_until {
    None => LivePlayback
    Some(until) => OfflineExport(until~)
  }
  let job = score_job(
    stage,
    catalog,
    request.window,
    request.hz,
    request.pools,
    target~,
  )
  let compiled = for result = job.advance() {
    if result is Some(s) {
      break s
    }
    continue job.advance()
  }
  (
    @compiled.pack(compiled.program, catalog, compiled.effects),
    info,
    compiled.spendings,
  )
}

///|
/// The program, what it plays, and what that spends of the budgets that
/// compiling decides.
pub fn PreparedScore::compile(
  self : PreparedScore,
  request : @compiled.Request,
  export_until? : @time.Rational,
) -> (@compiled.Output, ScoreInfo, Array[Spending]) raise SourceProblem {
  run_score_job(
    Write(self.pending),
    self.info(),
    self.catalog,
    request,
    export_until?,
  )
}

///|
/// How a pattern written as text goes on. `None` for a song, whose layout says
/// it, and for composed content, which keeps no pattern to ask.
pub fn ScoreInfo::repeat(self : ScoreInfo) -> @pattern.Repeat? {
  guard self.layout is Loop &&
    self.sources is Mini(sources) &&
    sources.roots.get(None) is Some(id) else {
    return None
  }
  Some(sources.nodes[id.0].repeat())
}
