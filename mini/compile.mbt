///|
/// The layout of the source before any transport is attached.
pub enum ScoreLayout {
  Loop
  Song(@time.Rational, repeat~ : Bool)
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
  priv sources : ScoreLayers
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
  self.sources.samples(All)
}

///|
pub fn compile_for(
  input : PlaybackInput,
  request : @compiled.Request,
) -> (@compiled.Output, ScoreInfo) raise SourceProblem {
  let tracked = input.resolve()
  let score = tracked.score
  let job = score_job(Write(tracked), request.window, request.hz, request.keys)
  let compiled = for result = job.advance() {
    if result is Some(s) {
      break s
    }
    continue job.advance()
  }
  (@compiled.pack(compiled.program, input.catalog), score.info)
}
