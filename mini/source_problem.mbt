///|
/// Why a source cannot be played, decided where the parser finds it.
#derive(Eq, Debug)
pub(all) suberror SourceProblem {
  /// The code is wrong at this UTF-16 offset into the whole source.
  Mistake(Int32, String)
  /// A mistake: no sound has the name here. The message may suggest others.
  UnknownSound(Int32, String)
  /// A mistake about a call. The message says what is wrong by itself; the answer
  /// is how it is right.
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
  Budget(BudgetUse)
  /// A budget that ran out at this UTF-16 offset, before all was counted.
  Exhausted(PlaybackBudget, Int32)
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
fn check_length(text : String) -> Unit raise SourceProblem {
  refuse_over([Spending::counted(TextLength, text.length(), MAX_SOURCE_LENGTH)])
}

///|
/// Where it is in the whole source, a UTF-16 offset, when that is known.
pub fn SourceProblem::at(self : SourceProblem) -> Int32? {
  match self {
    Mistake(at, _)
    | UnknownSound(at, _)
    | Answered(at, _, _)
    | OverLimit(Exhausted(_, at)) => Some(at)
    OverLimit(_) | Internal(_) => None
  }
}

///|
/// What the author reads. Its place, if any, is reported separately.
pub fn SourceProblem::message(self : SourceProblem) -> String {
  match self {
    Mistake(_, message)
    | UnknownSound(_, message)
    | Answered(_, message, _)
    | Internal(message) => message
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
