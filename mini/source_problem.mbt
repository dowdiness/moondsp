///|
/// Why a source cannot be played, decided where the parser finds it.
#derive(Eq, Debug)
pub(all) suberror SourceProblem {
  /// The code is wrong at this UTF-16 offset into the whole source.
  Mistake(Int32, String)
  /// A mistake with what would be right. The message says by itself what is wrong.
  Answered(Int32, String, Answer)
  /// The code is valid but exceeds a capacity or evaluation limit.
  OverLimit(SourceLimit)
  /// The compiler broke one of its own invariants; the author cannot fix it.
  Internal(String)
}

///|
#derive(Eq, Debug)
pub(all) enum SourceLimit {
  /// More of a budget than there is.
  Budget(@song.BudgetUse)
  /// A budget that ran out at this UTF-16 offset, before all was counted.
  Exhausted(@song.PlaybackBudget, Int32)
  /// Brackets, calls, or transform chains nested deeper than this.
  Nesting(Int32)
  EntryPeriod
  /// A Euclidean rhythm over 128 steps.
  EuclideanSteps
  /// A notation projection over 256 source nodes.
  NotationNodes
  /// Score VM compile-time nesting or capacity limit.
  VmBudget(@score.VmCompileError)
}

///|
/// Refuse a text that is too long to read.
fn refuse_over(spendings : Array[@song.Spending]) -> Unit raise SourceProblem {
  @song.refuse_over(spendings) catch {
    err => raise SourceProblem::from_song(err)
  }
}

///|
fn check_length(text : String) -> Unit raise SourceProblem {
  refuse_over([
    @song.Spending::counted(TextLength, text.length(), MAX_SOURCE_LENGTH),
  ])
}

///|
pub fn SourceProblem::from_song(problem : @song.SongProblem) -> SourceProblem {
  match problem {
    @song.SongProblem::Invalid(at, message) => Mistake(at.unwrap_or(0), message)
    @song.SongProblem::Internal(message) => Internal(message)
    @song.SongProblem::OverLimit(limit) =>
      OverLimit(
        match limit {
          @song.SongLimit::Budget(use_) => Budget(use_)
          @song.SongLimit::Exhausted(budget, at) => Exhausted(budget, at)
          @song.SongLimit::Nesting(depth) => Nesting(depth)
          @song.SongLimit::EntryPeriod => EntryPeriod
        },
      )
  }
}

///|
/// Where it is in the whole source, a UTF-16 offset, when that is known.
pub fn SourceProblem::at(self : SourceProblem) -> Int32? {
  match self {
    Mistake(at, _) | Answered(at, _, _) | OverLimit(Exhausted(_, at)) =>
      Some(at)
    OverLimit(Budget(over)) =>
      over.steepest().bind(step => step.position).map(p => p.at)
    OverLimit(_) | Internal(_) => None
  }
}

///|
/// What the author reads. Its place, if any, is reported separately.
pub fn SourceProblem::message(self : SourceProblem) -> String {
  match self {
    Mistake(_, message) | Answered(_, message, _) | Internal(message) => message
    OverLimit(limit) =>
      match limit {
        Budget(use_) => "\{use_}"
        Exhausted(budget, _) => "the score is over the limit for \{budget}"
        Nesting(depth) => "source exceeds nesting depth \{depth}"
        EntryPeriod =>
          "pattern repeats only after more than \{@pattern.MAX_PERIOD} cycles"
        EuclideanSteps => "Euclidean rhythm exceeds \{@rhythm.MAX_STEPS} steps"
        NotationNodes => "notation projection exceeds 256 source nodes"
        VmBudget(error) => "\{error}"
      }
  }
}

///|
/// Human-readable diagnostic text for callers that only display the problem.
pub impl Show for SourceProblem with fn output(self, logger) {
  if self.at() is Some(at) {
    logger <+ "position \{at}: "
  }
  logger.write_string(self.message())
}

///|
pub extend SourceProblem with Show::{to_string}

///|
/// An advisory notice about a valid source, positioned at a UTF-16 offset into
/// the whole source. Warnings do not refuse playback.
#derive(Eq, Debug)
pub struct SourceWarning {
  at : Int32
  message : String
}

///|
fn SourceWarning::SourceWarning(at : Int32, detail : String) -> SourceWarning {
  { at, message: detail, }
}

///|
pub impl Show for SourceWarning with fn output(self, logger) {
  logger <+ "position \{self.at}: \{self.message}"
}

///|
pub extend SourceWarning with Show::{to_string}

///|
/// The problem as a page shows it: what kind it is, and where it is, if one place
/// is to blame.
pub fn SourceProblem::wire_json(self : SourceProblem) -> Json {
  let kind = match self {
    Mistake(_) | Answered(_) => "mistake"
    OverLimit(_) => "over-limit"
    Internal(_) => "internal"
  }
  let at = match self.at() {
    Some(at) => Json(at)
    None => Json::null()
  }
  { "kind": Json(kind), "at": at, "message": Json(self.message()) }
}
