///|
#derive(Eq, @debug.Debug)
pub(all) struct Position {
  at : Int32
  line : Int32
  column : Int32
}

///|
#derive(Eq, @debug.Debug)
pub(all) enum Problem {
  Mistake(Position, String)
  OverLimit(@mini.SourceLimit)
  Internal(String)
}

///|
pub fn Problem::message(self : Problem) -> String {
  match self {
    Mistake(_, message) | Internal(message) => message
    OverLimit(limit) => @mini.SourceProblem::OverLimit(limit).message()
  }
}

///|
#derive(Eq, @debug.Debug)
pub(all) enum Refusal {
  Unready(Problem)
  Invalid(Problem)
  OffTempo(@player.TempoOutOfRange)
  Uncued(@player.AdmissionError)
}

///|
pub fn Refusal::message(self : Refusal) -> String {
  match self {
    Unready(problem) | Invalid(problem) => problem.message()
    OffTempo(error) => error.message()
    Uncued(error) => error.message()
  }
}

///|
pub(all) enum Verdict {
  Accepted(@player.Cue, outline~ : Array[@mini.PartOutline])
  Refused(Refusal)
}

///|
pub(all) struct Report {
  sample_rate : Int32
  block_size : Int32
  verdict : Verdict
}

///|
#derive(Eq, @debug.Debug)
pub(all) suberror UnsupportedFormat {
  UnsupportedFormat(sample_rate~ : Int32, block_size~ : Int32)
}

///|
pub fn UnsupportedFormat::message(self : UnsupportedFormat) -> String {
  let UnsupportedFormat(sample_rate~, block_size~) = self
  "the player cannot run \{block_size}-frame blocks at \{sample_rate} Hz"
}

///|
#derive(Eq, @debug.Debug)
pub(all) suberror UnreadableSource {
  UnreadableSource(@mini.DraftEditError)
}

///|
pub fn UnreadableSource::message(self : UnreadableSource) -> String {
  let UnreadableSource(error) = self
  let reason = match error {
    InvalidEdit(message) => message
    WrongBase => "stale draft version"
    IdentityExhausted => "source identities exhausted"
  }
  "cannot read the source: \{reason}"
}

///|
pub fn player(
  sample_rate~ : Int32,
  block_size~ : Int32,
  samples? : @moondsp.SampleStore,
) -> @player.Player raise UnsupportedFormat {
  try {
    let context = @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(sample_rate.to_double()),
      block_size~,
      samples?,
    )
    @player.Player(context, @sounds.standard())
  } catch {
    _ => raise UnsupportedFormat(sample_rate~, block_size~)
  }
}

///|
pub fn check(
  text : String,
  player : @player.Player,
) -> Verdict raise UnreadableSource {
  let draft = @mini.Draft(text) catch { error => raise UnreadableSource(error) }
  draft.check_playback_within(player.query_window()) |> ignore
  let input = match draft.prepare_playback() {
    Ok(input) => input
    Err(diagnostic) =>
      return Refused(Unready(source_problem(text, diagnostic.problem())))
  }
  let score = player.compile(input) catch {
    InvalidSource(problem) =>
      return Refused(Invalid(source_problem(text, problem)))
    Tempo(error) => return Refused(OffTempo(error))
  }
  guard draft.song_outline() is Some(outline) else {
    abort("a draft ready to play is parsed")
  }
  Accepted(player.cue(score), outline~) catch {
    error => Refused(Uncued(error))
  }
}

///|
fn source_problem(text : String, problem : @mini.SourceProblem) -> Problem {
  match problem {
    Mistake(at, message) => Mistake(position(text, at), message)
    OverLimit(limit) => OverLimit(limit)
    Internal(message) => Internal(message)
  }
}

///|
fn position(text : String, at : Int32) -> Position {
  let mut line = 1
  let mut line_start = 0
  for i in 0..<@cmp.minimum(at, text.length()) {
    if text[i] == '\n'.to_int().to_uint16() {
      line += 1
      line_start = i + 1
    }
  }
  { at, line, column: at - line_start + 1, }
}
