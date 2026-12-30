///|
struct Score {
  bound : @model.BoundScore[@scheduler.PatternScheduler]
  sounds : ReadOnlyArray[@scheduler.PoolSpec]
  effects : @compiled.WrittenEffects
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
  let (program, catalog, effects) = @compiled.unpack(out)
  let score : Score = {
    bound: @model.bind(target, program, catalog),
    sounds,
    effects,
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
  tempo : @meter.Tempo,
  effects~ : @scheduler.PlayableEffects,
) -> @scheduler.ExecutableScore raise @scheduler.FitError {
  guard effects.written.length() == self.effects.written.length() else {
    abort("not the effects of this score")
  }
  @scheduler.at(
    @port.Candidate(self.bound),
    tempo,
    sounds=self.sounds,
    effects~,
  )
}

///|
/// The effects that stand after its phrases, to be made for `Score::at` in this order.
pub fn effects(s : Score) -> @compiled.WrittenEffects {
  s.effects
}

///|
pub fn tempo(s : Score) -> @meter.Tempo {
  @read.tempo(s.bound.program)
}

///|
pub fn catalog(s : Score) -> @palette.Catalog {
  s.bound.catalog
}

///|
pub fn replacement(
  exchange : @scheduler.Exchange,
) -> @scheduler.Replacement raise @scheduler.ReplaceError {
  let { base, next, } = @scheduler.comparison(@port.key, exchange)
  exchange.replacement(@port.Comparison(@build.compare_scores(base, next)))
}

///|
/// The score as numbers, for `from_words` with an owner in another instance that has the
/// same sounds.
pub fn words(score : Score, info : @mini.ScoreInfo) -> FixedArray[Int32] {
  let { bound: { program, catalog, }, effects, .. } = score
  @compiled.pack(program, catalog, effects).words(
    samples=ReadOnlyArray::from_iter(
      info.samples().iter().map(sample => sample.sound.slot),
    ),
  )
}

///|
/// The score that `words` gave there.
pub fn from_words(
  owner : @scheduler.PatternScheduler,
  words : FixedArray[Int32],
  catalog~ : @palette.Catalog,
  sounds~ : ReadOnlyArray[@scheduler.PoolSpec],
) -> (Score, @mini.ScoreInfo) {
  let (out, slots) = @compiled.Output::from_words(words, catalog)
  let (program, catalog, effects) = @compiled.unpack(out)
  let info = @mini.ScoreInfo::of_output(
    out,
    [
      for slot in slots => catalog.samples()[slot]
    ],
  )
  let target = @scheduler.destination(@port.key, owner).0
  ({ bound: @model.bind(target, program, catalog), sounds, effects, }, info)
}
