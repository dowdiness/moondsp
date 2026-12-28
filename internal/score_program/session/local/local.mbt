///|
struct Score {
  bound : @model.BoundScore[@scheduler.PatternScheduler]
  places : @compiled.Places
}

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
          @compiled.PoolProfile(
            keys=pool.keys,
            max_voices=pool.max_voices,
            has_body=pool.has_body,
          )
        }
      ],
    ),
  )
}

///|
fn bind_compiled(
  owner : @scheduler.PatternScheduler,
  prepared : @mini.PreparedScore,
  window? : @pattern.QueryWindow,
  export_until? : @time.Rational,
) -> (Score, @mini.ScoreInfo, Array[@mini.Spending]) raise @mini.SourceProblem {
  let target = @scheduler.destination(@port.key, owner).0
  let (out, settings, spendings) = prepared.compile(
    request(owner, window),
    export_until?,
  )
  let (program, catalog, places) = @compiled.unpack(out)
  let score : Score = {
    bound: @model.bind(target, program, catalog),
    places,
  }
  (score, settings, spendings)
}

///|
pub fn compile(
  owner : @scheduler.PatternScheduler,
  prepared : @mini.PreparedScore,
) -> (Score, @mini.ScoreInfo, Array[@mini.Spending]) raise @mini.SourceProblem {
  bind_compiled(owner, prepared)
}

///|
pub fn compile_for_export(
  owner : @scheduler.PatternScheduler,
  prepared : @mini.PreparedScore,
  window : @pattern.QueryWindow,
  until : @time.Rational,
) -> (Score, @mini.ScoreInfo, Array[@mini.Spending]) raise @mini.SourceProblem {
  bind_compiled(owner, prepared, window~, export_until=until)
}

///|
pub fn Score::at(
  self : Score,
  tempo : @transport.Tempo,
  places~ : @scheduler.Places,
) -> @scheduler.ExecutableScore raise @scheduler.FitError {
  guard places.length() == self.places.written.length() else {
    abort("not the effects of this score")
  }
  @scheduler.at(@port.Candidate(self.bound), tempo, places~)
}

///|
/// The effects that stand after its phrases, to be made for `Score::at` in this order.
pub fn places(s : Score) -> @compiled.Places {
  s.places
}

///|
pub fn tempo(s : Score) -> @transport.Tempo {
  @read.tempo(s.bound.program)
}

///|
pub fn catalog(s : Score) -> @sound.Catalog {
  s.bound.catalog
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
