///|
struct Score(@model.BoundScore[@scheduler.PatternScheduler])

///|
fn request(
  owner : @scheduler.PatternScheduler,
  window : @pattern.QueryWindow?,
) -> @compiled.Request {
  let p = @model.profile(@scheduler.destination(@port.key, owner).0)
  @compiled.Request(
    window=window.unwrap_or(p.window),
    hz=p.hz,
    pools=ReadOnlyArray::from_array(
      [
        for pool in p.pools => {
          @compiled.PoolProfile(keys=pool.keys, max_voices=pool.max_voices)
        }
      ],
    ),
  )
}

///|
pub fn budget_uses(
  owner : @scheduler.PatternScheduler,
  draft : @mini.Draft,
) -> Array[@mini.BudgetUse] raise @mini.SourceProblem {
  draft.budget_uses(request(owner, None))
}

///|
fn bind_compiled(
  owner : @scheduler.PatternScheduler,
  prepared : @mini.PreparedScore,
  window? : @pattern.QueryWindow,
  export_until? : @time.Rational,
) -> (Score, @mini.ScoreInfo) raise @mini.SourceProblem {
  let target = @scheduler.destination(@port.key, owner).0
  let (out, settings) = prepared.compile(request(owner, window), export_until?)
  let (program, catalog) = @compiled.unpack(out)
  (Score(@model.bind(target, program, catalog)), settings)
}

///|
pub fn compile(
  owner : @scheduler.PatternScheduler,
  prepared : @mini.PreparedScore,
) -> (Score, @mini.ScoreInfo) raise @mini.SourceProblem {
  bind_compiled(owner, prepared)
}

///|
pub fn compile_for_export(
  owner : @scheduler.PatternScheduler,
  prepared : @mini.PreparedScore,
  window : @pattern.QueryWindow,
  until : @time.Rational,
) -> (Score, @mini.ScoreInfo) raise @mini.SourceProblem {
  bind_compiled(owner, prepared, window~, export_until=until)
}

///|
pub fn Score::at(
  self : Score,
  tempo : @transport.Tempo,
) -> @scheduler.ExecutableScore raise @scheduler.FitError {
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
pub fn replacement(
  playback : @scheduler.ExecutableScore,
) -> @scheduler.Replacement raise @scheduler.ReplaceError {
  let { base, next, } = @scheduler.comparison(@port.key, playback)
  @scheduler.replacement(
    playback,
    @port.Comparison(@build.compare_scores(base, next)),
  )
}
