///|
/// The layout of the source before any transport is attached.
pub enum ScoreLayout {
  Loop
  Song(@time.Rational, repeat~ : Bool)
}

///|
priv enum ScoreSources {
  Mini(ScoreLayers)
  Composed(Array[@sound.Sample])
}

///|
/// Immutable authoring information shared by the document checker and the
/// score compiler. Only the latter produces an executable.
pub struct ScoreInfo {
  priv layout : ScoreLayout
  priv bpm : Double
  priv delay : DelayConfig
  priv master : MasterConfig
  priv outline : Array[PartOutline]
  priv sources : ScoreSources
  priv warnings : Array[SourceWarning]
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
pub fn ScoreInfo::samples(self : ScoreInfo) -> ArrayView[@sound.Sample] {
  match self.sources {
    Mini(layers) => layers.samples(All)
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
pub struct PreparedScore {
  priv pending : PendingScore
  priv catalog : @sound.Catalog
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
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
) -> PreparedScore raise SourceProblem {
  { pending: Composed(prepare_pattern(pattern, catalog)), catalog, }
}

///|
pub fn PreparedScore::from_song(
  song : @song.Song[@score.Pattern],
  repeat~ : Bool = false,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
) -> PreparedScore raise SourceProblem {
  { pending: Composed(prepare_song(song, repeat, catalog)), catalog, }
}

///|
fn run_score_job(
  stage : ScoreStage,
  info : ScoreInfo,
  catalog : @sound.Catalog,
  request : @compiled.Request,
  export_until? : @time.Rational,
) -> (@compiled.Output, ScoreInfo) raise SourceProblem {
  let target : CompileTarget = match export_until {
    None => LivePlayback
    Some(until) => OfflineExport(until~)
  }
  let job = score_job(
    stage,
    request.window,
    request.hz,
    request.keys,
    pool_voices?=request.pool_voices,
    target~,
  )
  let compiled = for result = job.advance() {
    if result is Some(s) {
      break s
    }
    continue job.advance()
  }
  (@compiled.pack(compiled.program, catalog), info)
}

///|
pub fn PreparedScore::compile(
  self : PreparedScore,
  request : @compiled.Request,
  export_until? : @time.Rational,
) -> (@compiled.Output, ScoreInfo) raise SourceProblem {
  run_score_job(
    Write(self.pending),
    self.info(),
    self.catalog,
    request,
    export_until?,
  )
}
