///|
/// Why a source cannot be played, decided where the parser finds it.
#derive(Eq, Debug)
pub(all) suberror SourceProblem {
  /// The code is wrong at this UTF-16 offset into the whole source.
  Mistake(Int32, String)
  /// The code is valid but exceeds what playback can afford.
  OverLimit(SourceLimit)
  /// The compiler broke one of its own invariants; the author cannot fix it.
  Internal(String)
}

///|
pub extend SourceProblem with Eq::{equal, not_equal}

///|
pub extend SourceProblem with Debug::{to_repr}

///|
#derive(Eq, Debug)
pub(all) enum SourceLimit {
  /// More than 8192 UTF-16 code units.
  Length
  /// Brackets, calls, or transform chains nested deeper than this.
  Nesting(Int32)
  /// A pattern could make one player query expand too far.
  PatternExpansion
  /// Overlapping song parts could make one player query expand too far.
  ArrangementExpansion
  EntryPeriod
  /// More than 128 song occurrences and gaps.
  Occurrences
  /// A Euclidean rhythm over 128 steps.
  EuclideanSteps
  /// A notation projection over 256 source nodes.
  NotationNodes
}

///|
pub extend SourceLimit with Eq::{equal, not_equal}

///|
pub extend SourceLimit with Debug::{to_repr}

///|
/// What the author reads; a mistake's position is reported separately.
pub fn SourceProblem::message(self : SourceProblem) -> String {
  match self {
    Mistake(_, message) | Internal(message) => message
    OverLimit(limit) =>
      match limit {
        Length => "playback source exceeds 8192 characters"
        Nesting(depth) => "source exceeds nesting depth \{depth}"
        PatternExpansion => "playback source exceeds the query expansion limit"
        ArrangementExpansion =>
          "playback arrangement exceeds the query expansion limit"
        EntryPeriod =>
          "pattern repeats only after more than \{@pattern.MAX_PERIOD} cycles"
        Occurrences => "playback arrangement exceeds 128 occurrences"
        EuclideanSteps =>
          "Euclidean rhythm exceeds \{EUCLIDEAN_STEP_LIMIT} steps"
        NotationNodes => "notation projection exceeds 256 source nodes"
      }
  }
}

///|
/// One line of text for callers that only display the problem.
pub impl Show for SourceProblem with fn output(self, logger) {
  match self {
    Mistake(at, message) => logger.write_string("position \{at}: \{message}")
    _ => logger.write_string(self.message())
  }
}

///|
pub extend SourceProblem with Show::{to_string}

///|
/// An advisory notice about a valid source, positioned at a UTF-16 offset into
/// the whole source. Warnings do not refuse playback.
#derive(Eq, Debug)
pub struct SourceWarning {
  priv at : Int32
  priv detail : String
}

///|
fn SourceWarning::SourceWarning(at : Int32, detail : String) -> SourceWarning {
  { at, detail, }
}

///|
pub fn SourceWarning::at(self : SourceWarning) -> Int32 {
  self.at
}

///|
pub fn SourceWarning::message(self : SourceWarning) -> String {
  self.detail
}

///|
pub extend SourceWarning with Eq::{equal, not_equal}

///|
pub extend SourceWarning with Debug::{to_repr}

///|
pub impl Show for SourceWarning with fn output(self, logger) {
  logger.write_string("position \{self.at}: \{self.detail}")
}

///|
pub extend SourceWarning with Show::{to_string}
