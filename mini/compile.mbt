///|
/// The layout of the source before any transport is attached.
pub enum ScoreLayout {
  Loop
  Song(@time.Rational, repeat~ : Bool)
}

///|
priv enum ScoreSources {
  Mini(ScoreLayers)
  Direct(Array[@sound.Sample])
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
    Direct(samples) => samples[:]
  }
}

///|
fn run_score_job(
  stage : ScoreStage,
  info : ScoreInfo,
  catalog : @sound.Catalog,
  request : @compiled.Request,
) -> (@compiled.Output, ScoreInfo) raise SourceProblem {
  let job = score_job(stage, request.window, request.hz, request.keys)
  let compiled = for result = job.advance() {
    if result is Some(s) {
      break s
    }
    continue job.advance()
  }
  (@compiled.pack(compiled.program, catalog), info)
}

///|
pub fn compile_for(
  input : PlaybackInput,
  request : @compiled.Request,
) -> (@compiled.Output, ScoreInfo) raise SourceProblem {
  let tracked = input.resolve()
  run_score_job(Write(tracked), tracked.score.info, input.catalog, request)
}

///|
/// Compile a programmatic `@score.Pattern` into a bounded score program for
/// real-time playback against `catalog`.
pub fn compile_pattern(
  pattern : @score.Pattern,
  request : @compiled.Request,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
) -> (@compiled.Output, ScoreInfo) raise SourceProblem {
  let direct = prepare_direct_pattern(pattern, catalog)
  run_score_job(WriteDirect(direct), direct.info, catalog, request)
}

///|
/// Compile a programmatic `@song.Song[@score.Pattern]` into a bounded score
/// program for real-time playback against `catalog`.
pub fn compile_song(
  song : @song.Song[@score.Pattern],
  request : @compiled.Request,
  repeat~ : Bool = false,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
) -> (@compiled.Output, ScoreInfo) raise SourceProblem {
  let direct = prepare_direct_song(song, repeat, catalog)
  run_score_job(WriteDirect(direct), direct.info, catalog, request)
}
