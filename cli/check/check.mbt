///|
#derive(Eq, @debug.Debug)
pub(all) enum Stage {
  Draft
  Compile
  Admission
}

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
  Tempo(String)
  Admission(String)
}

///|
pub fn Problem::message(self : Problem) -> String {
  match self {
    Mistake(_, message)
    | Internal(message)
    | Tempo(message)
    | Admission(message) => message
    OverLimit(limit) => @mini.SourceProblem::OverLimit(limit).message()
  }
}

///|
#derive(Eq, @debug.Debug)
pub(all) enum Verdict {
  Accepted(kind~ : @player.ScoreKind, bpm~ : Double)
  Refused(Stage, Problem)
}

///|
#derive(Eq, @debug.Debug)
pub struct Report {
  sample_rate : Int32
  block_size : Int32
  verdict : Verdict
}

///|
#derive(Eq, @debug.Debug)
pub(all) suberror CheckError {
  UnsupportedFormat(sample_rate~ : Int32, block_size~ : Int32)
  UnreadableSource(@mini.DraftEditError)
}

///|
pub fn CheckError::message(self : CheckError) -> String {
  match self {
    UnsupportedFormat(sample_rate~, block_size~) =>
      "the player cannot run \{block_size}-frame blocks at \{sample_rate} Hz"
    UnreadableSource(InvalidEdit(message)) =>
      "cannot read the source: \{message}"
    UnreadableSource(WrongBase) => "cannot read the source: stale draft version"
    UnreadableSource(IdentityExhausted) =>
      "cannot read the source: source identities exhausted"
  }
}

///|
pub fn check(
  text : String,
  sample_rate~ : Int32,
  block_size~ : Int32,
) -> Report raise CheckError {
  let report = verdict => { sample_rate, block_size, verdict, }
  let unsupported = UnsupportedFormat(sample_rate~, block_size~)
  guard @scheduler.max_query_window_for(
      sample_rate=sample_rate.to_double(),
      block_size~,
    )
    is Ok(window) else {
    raise unsupported
  }
  let player = @player.Player(
    @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(sample_rate.to_double()),
      block_size~,
    ),
    @sounds.standard(),
  ) catch {
    _ => raise unsupported
  }
  let draft = @mini.Draft(text) catch { error => raise UnreadableSource(error) }
  draft.check_playback_within(window) |> ignore
  let input = match draft.prepare_playback() {
    Ok(input) => input
    Err(diagnostic) =>
      return report(Refused(Draft, source_problem(text, diagnostic.problem())))
  }
  let score = player.compile(input) catch {
    InvalidSource(problem) =>
      return report(Refused(Compile, source_problem(text, problem)))
    Tempo(error) => return report(Refused(Compile, Tempo(error.message())))
  }
  player.restart(score) catch {
    error => return report(Refused(Admission, Admission(error.message())))
  }
  guard player.mode() is Some(kind) else {
    abort("a player that admitted a score has a mode")
  }
  report(Accepted(kind~, bpm=player.bpm()))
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
