///|
struct Score(@model.BoundScore[@scheduler.PatternScheduler])

///|
fn bind_compiled(
  owner : @scheduler.PatternScheduler,
  run : (@compiled.Request) -> (@compiled.Output, @mini.ScoreInfo) raise @mini.SourceProblem,
  window? : @pattern.QueryWindow,
) -> (Score, @mini.ScoreInfo) raise @mini.SourceProblem {
  let target = @scheduler.destination(@port.key, owner).0
  let p = @model.profile(target)
  let (out, settings) = run({
    window: window.unwrap_or(p.window),
    hz: p.hz,
    keys: p.keys,
  })
  let (program, catalog) = @compiled.unpack(out)
  (Score(@model.bind(target, program, catalog)), settings)
}

///|
pub fn compile(
  owner : @scheduler.PatternScheduler,
  input : @mini.PlaybackInput,
) -> (Score, @mini.ScoreInfo) raise @mini.SourceProblem {
  bind_compiled(owner, req => @mini.compile_for(input, req))
}

///|
pub fn compile_for_export(
  owner : @scheduler.PatternScheduler,
  input : @mini.PlaybackInput,
  window : @pattern.QueryWindow,
  until : @time.Rational,
) -> (Score, @mini.ScoreInfo) raise @mini.SourceProblem {
  bind_compiled(
    owner,
    req => @mini.compile_for(input, req, export_until=until),
    window~,
  )
}

///|
pub fn compile_pattern(
  owner : @scheduler.PatternScheduler,
  pattern : @score.Pattern,
  catalog : @sound.Catalog,
) -> (Score, @mini.ScoreInfo) raise @mini.SourceProblem {
  bind_compiled(owner, req => @mini.compile_pattern(pattern, req, catalog~))
}

///|
pub fn compile_pattern_for_export(
  owner : @scheduler.PatternScheduler,
  pattern : @score.Pattern,
  catalog : @sound.Catalog,
  window : @pattern.QueryWindow,
  until : @time.Rational,
) -> (Score, @mini.ScoreInfo) raise @mini.SourceProblem {
  bind_compiled(
    owner,
    req => @mini.compile_pattern(pattern, req, catalog~, export_until=until),
    window~,
  )
}

///|
pub fn compile_song(
  owner : @scheduler.PatternScheduler,
  song : @song.Song[@score.Pattern],
  repeat~ : Bool = false,
  catalog : @sound.Catalog,
) -> (Score, @mini.ScoreInfo) raise @mini.SourceProblem {
  bind_compiled(owner, req => @mini.compile_song(song, req, repeat~, catalog~))
}

///|
pub fn compile_song_for_export(
  owner : @scheduler.PatternScheduler,
  song : @song.Song[@score.Pattern],
  repeat~ : Bool = false,
  catalog : @sound.Catalog,
  window : @pattern.QueryWindow,
  until : @time.Rational,
) -> (Score, @mini.ScoreInfo) raise @mini.SourceProblem {
  bind_compiled(
    owner,
    req => @mini.compile_song(song, req, repeat~, catalog~, export_until=until),
    window~,
  )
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
