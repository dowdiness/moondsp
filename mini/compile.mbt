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
priv enum PreparedBody {
  Tracked(TrackedScore, @sound.Catalog)
  Direct(DirectScore, @sound.Catalog)
}

///|
/// A parsed, catalog-validated score ready for inspection and compilation
/// into either a live cue or a finite offline export without re-parsing.
pub struct PreparedScore {
  priv body : PreparedBody
}

///|
pub fn PreparedScore::info(self : PreparedScore) -> ScoreInfo {
  match self.body {
    Tracked(tracked, _) => tracked.score.info
    Direct(direct, _) => direct.info
  }
}

///|
pub fn PreparedScore::from_input(
  input : PlaybackInput,
) -> PreparedScore raise SourceProblem {
  { body: Tracked(input.resolve(), input.catalog), }
}

///|
pub fn PreparedScore::from_pattern(
  pattern : @score.Pattern,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
) -> PreparedScore raise SourceProblem {
  { body: Direct(prepare_direct_pattern(pattern, catalog), catalog), }
}

///|
pub fn PreparedScore::from_song(
  song : @song.Song[@score.Pattern],
  repeat~ : Bool = false,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
) -> PreparedScore raise SourceProblem {
  { body: Direct(prepare_direct_song(song, repeat, catalog), catalog), }
}

///|
fn run_score_job(
  stage : ScoreStage,
  info : ScoreInfo,
  catalog : @sound.Catalog,
  request : @compiled.Request,
  export_until? : @time.Rational,
) -> (@compiled.Output, ScoreInfo) raise SourceProblem {
  let job = score_job(
    stage,
    request.window,
    request.hz,
    request.keys,
    export_until?,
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
  match self.body {
    Tracked(tracked, catalog) =>
      run_score_job(
        Write(tracked),
        tracked.score.info,
        catalog,
        request,
        export_until?,
      )
    Direct(direct, catalog) =>
      run_score_job(
        WriteDirect(direct),
        direct.info,
        catalog,
        request,
        export_until?,
      )
  }
}

///|
pub fn compile_for(
  input : PlaybackInput,
  request : @compiled.Request,
  export_until? : @time.Rational,
) -> (@compiled.Output, ScoreInfo) raise SourceProblem {
  PreparedScore::from_input(input).compile(request, export_until?)
}

///|
/// Compile a programmatic `@score.Pattern` into a bounded score program for
/// real-time playback or finite offline export against `catalog`.
pub fn compile_pattern(
  pattern : @score.Pattern,
  request : @compiled.Request,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
  export_until? : @time.Rational,
) -> (@compiled.Output, ScoreInfo) raise SourceProblem {
  PreparedScore::from_pattern(pattern, catalog~).compile(request, export_until?)
}

///|
/// Compile a programmatic `@song.Song[@score.Pattern]` into a bounded score
/// program for real-time playback or finite offline export against `catalog`.
pub fn compile_song(
  song : @song.Song[@score.Pattern],
  request : @compiled.Request,
  repeat~ : Bool = false,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
  export_until? : @time.Rational,
) -> (@compiled.Output, ScoreInfo) raise SourceProblem {
  PreparedScore::from_song(song, repeat~, catalog~).compile(
    request,
    export_until?,
  )
}
