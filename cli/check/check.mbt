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
  OffTempo(@transport.TempoOutOfRange)
  Uncued(@player.AdmissionError)
}

///|
pub fn Refusal::message(self : Refusal) -> String {
  match self {
    Unready(problem) => problem.message()
    OffTempo(error) => error.message()
    Uncued(error) => error.message()
  }
}

///|
#derive(Eq, @debug.Debug)
pub(all) struct Warning {
  position : Position
  message : String
}

///|
/// A cue and its authored metadata from the same accepted score and player.
pub struct AcceptedScore {
  player : @player.Player
  cue : @player.Cue
  warnings : Array[Warning]
}

///|
pub(all) enum Verdict {
  Accepted(AcceptedScore)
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
pub(all) suberror PlayerSetupError {
  UnsupportedFormat(sample_rate~ : Int32, block_size~ : Int32)
  IncompatibleCatalog
}

///|
pub fn PlayerSetupError::message(self : PlayerSetupError) -> String {
  match self {
    UnsupportedFormat(sample_rate~, block_size~) =>
      "the player cannot run \{block_size}-frame blocks at \{sample_rate} Hz"
    IncompatibleCatalog =>
      "the catalog contains instruments that are not in the standard sound bank"
  }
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
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
) -> @player.Player raise PlayerSetupError {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(sample_rate.to_double()),
    block_size~,
  ) catch {
    _ => raise UnsupportedFormat(sample_rate~, block_size~)
  }
  @player.Player(context, @sounds.standard(), catalog~) catch {
    @player.SetupError::IncompatibleCatalog
    | @player.SetupError::ConflictingVoiceName(_) => raise IncompatibleCatalog
    _ => raise UnsupportedFormat(sample_rate~, block_size~)
  }
}

///|
pub fn check(
  text : String,
  player : @player.Player,
) -> Verdict raise UnreadableSource {
  let draft = @mini.Draft(text, catalog=player.catalog()) catch {
    error => raise UnreadableSource(error)
  }
  let info = match draft.check_playback_within(player.query_window()) {
    Ok(info) => info
    Err(diagnostic) =>
      return Refused(Unready(source_problem(text, diagnostic.problem())))
  }
  ignore(
    @transport.Tempo(info.bpm()) catch {
      error => return Refused(OffTempo(error))
    },
  )
  let input = match draft.prepare_playback() {
    Ok(input) => input
    Err(diagnostic) =>
      return Refused(Unready(source_problem(text, diagnostic.problem())))
  }
  let cue = player.compile(input) catch {
    Input(error) => raise UnreadableSource(error)
    Source(error) => return Refused(Unready(source_problem(text, error)))
    Refused(error) => return Refused(Uncued(error))
  }
  let warnings = cue.score().info
    .warnings()
    .map(warning => {
      position: position(text, warning.at()),
      message: warning.message(),
    })
  Accepted({ player, cue, warnings, })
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
