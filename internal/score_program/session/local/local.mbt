///|
struct Score(@model.BoundScore[@scheduler.PatternScheduler])

///|
pub fn compile(
  owner : @scheduler.PatternScheduler,
  input : @mini.PlaybackInput,
) -> (Score, @mini.Compilation) raise @mini.SourceProblem {
  let target = @scheduler.destination(@port.key, owner).0
  let p = @model.profile(target)
  let (out, settings) = @mini.compile_for(input, {
    window: p.window,
    hz: p.hz,
    keys: p.keys,
  })
  let (program, catalog) = @compiled.unpack(out)
  (Score(@model.bind(target, program, catalog)), settings)
}

///|
pub fn Score::at(
  self : Score,
  tempo : @transport.Tempo,
) -> @scheduler.Playable raise @scheduler.FitError {
  @scheduler.at(@port.Candidate(self.0), tempo)
}

///|
pub fn tempo(s : Score) -> @transport.Tempo {
  @read.tempo(s.0.program)
}

///|
pub fn catalog(s : Score) -> @sound.Catalog {
  s.0.catalog
}

///|
pub fn song(s : Score) -> Bool {
  s.0.is_song()
}

///|
pub fn ending(s : Score) -> @time.Rational? {
  s.0.finite_end()
}

///|
pub fn reader_count(s : Score) -> Int32 {
  @scheduler.reader_count(@port.Candidate(s.0))
}

///|
pub fn replace(
  playback : @scheduler.Playable,
) -> Unit raise @scheduler.ReplaceError {
  let { base, next, } = @scheduler.comparison(@port.key, playback)
  let edit : @read.ScoreMatch = @build.compare_scores(base, next)
  match @scheduler.switch_score(playback, @port.Comparison(edit)) {
    Accepted => ()
    RestartRequired => raise @scheduler.ReplaceError::ArrangementChanged
    EvaluationLimit => raise @scheduler.ReplaceError::EvaluationLimit
    InvalidComparison => abort("local comparison lost its owner or base")
  }
}
