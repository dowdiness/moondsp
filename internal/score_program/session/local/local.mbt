///|
struct Score {
  bound : @model.BoundScore[@scheduler.PatternScheduler]
  sounds : ReadOnlyArray[@scheduler.PoolSpec]
  places : @compiled.Places
}

///|
fn request(
  owner : @scheduler.PatternScheduler,
  window : @pattern.QueryWindow?,
  sounds : ReadOnlyArray[@scheduler.PoolSpec],
) -> @compiled.Request {
  let p = @model.profile(@scheduler.destination(@port.key, owner).0)
  @compiled.Request(
    window=window.unwrap_or(p.window),
    hz=p.hz,
    pools=ReadOnlyArray::from_array(
      [
        for sound in sounds => {
          @compiled.PoolProfile(
            keys=sound.keys(),
            max_voices=sound.voices,
            has_body=sound.body is Some(_),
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
  sounds : ReadOnlyArray[@scheduler.PoolSpec],
  window? : @pattern.QueryWindow,
  export_until? : @time.Rational,
) -> (Score, @mini.ScoreInfo, Array[@mini.Spending]) raise @mini.SourceProblem {
  let target = @scheduler.destination(@port.key, owner).0
  let (out, settings, spendings) = prepared.compile(
    request(owner, window, sounds),
    export_until?,
  )
  let (program, catalog, places) = @compiled.unpack(out)
  let score : Score = {
    bound: @model.bind(target, program, catalog),
    sounds,
    places,
  }
  (score, settings, spendings)
}

///|
pub fn compile(
  owner : @scheduler.PatternScheduler,
  prepared : @mini.PreparedScore,
  sounds~ : ReadOnlyArray[@scheduler.PoolSpec],
) -> (Score, @mini.ScoreInfo, Array[@mini.Spending]) raise @mini.SourceProblem {
  bind_compiled(owner, prepared, sounds)
}

///|
pub fn compile_for_export(
  owner : @scheduler.PatternScheduler,
  prepared : @mini.PreparedScore,
  window : @pattern.QueryWindow,
  until : @time.Rational,
  sounds~ : ReadOnlyArray[@scheduler.PoolSpec],
) -> (Score, @mini.ScoreInfo, Array[@mini.Spending]) raise @mini.SourceProblem {
  bind_compiled(owner, prepared, sounds, window~, export_until=until)
}

///|
pub fn Score::at(
  self : Score,
  tempo : @transport.Tempo,
  places~ : @scheduler.PlaceSpecs,
) -> @scheduler.ExecutableScore raise @scheduler.FitError {
  guard places.written.length() == self.places.written.length() else {
    abort("not the effects of this score")
  }
  @scheduler.at(@port.Candidate(self.bound), tempo, sounds=self.sounds, places~)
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
  sounds~ : @scheduler.PoolChange,
  places~ : @scheduler.PlaceChange,
) -> @scheduler.Replacement raise @scheduler.ReplaceError {
  let { base, next, } = @scheduler.comparison(@port.key, playback)
  @scheduler.replacement(
    playback,
    @port.Comparison(@build.compare_scores(base, next)),
    sounds~,
    places~,
  )
}
