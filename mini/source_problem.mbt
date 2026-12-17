///|
/// Why a source cannot be played, decided where the parser finds it.
#derive(Eq, Debug)
pub(all) suberror SourceProblem {
  /// The code is wrong at this UTF-16 offset into the whole source.
  Mistake(Int32, String)
  /// The code is valid but exceeds a capacity or evaluation limit.
  OverLimit(SourceLimit)
  /// The compiler broke one of its own invariants; the author cannot fix it.
  Internal(String)
}

///|
pub extend SourceProblem with Eq::{equal, not_equal}

///|
pub extend SourceProblem with Debug::{to_repr}

///|
/// Which playback query-expansion bound was exceeded.
pub type ExpansionMetric = @pattern.QueryCostMetric

///|
/// What exceeded a playback query expansion limit, and by how much.
#derive(Eq, Debug)
pub(all) struct ExpansionDetail {
  /// Which bound was exceeded.
  metric : ExpansionMetric
  /// Measured cost, or `None` when exact-time arithmetic overflowed `Int64`.
  measured : Double?
  /// Maximum allowed value for `metric`.
  limit : Double
  /// The song section that triggered the refusal, when known.
  section : String?
  /// The offending `let` layer name (or `#N` for an unnamed stack branch), when known.
  layer : String?
}

///|
pub extend ExpansionDetail with Eq::{equal, not_equal}

///|
pub extend ExpansionDetail with Debug::{to_repr}

///|
#derive(Eq, Debug)
pub(all) enum SourceLimit {
  /// More than 8192 UTF-16 code units.
  Length
  /// Brackets, calls, or transform chains nested deeper than this.
  Nesting(Int32)
  /// UTF-16 start of the expression that exhausted the construction budget.
  ConstructionWork(Int32)
  /// UTF-16 position of the first record that did not fit in the score slot.
  ScoreCapacity(Int32)
  /// A pattern could make one query expand too far.
  PatternExpansion(ExpansionDetail)
  /// Overlapping song parts could make one player query expand too far.
  ArrangementExpansion(ExpansionDetail)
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
fn expansion_metric_label(metric : @pattern.QueryCostMetric) -> String {
  match metric {
    Events => "events"
    Work => "work"
    Depth => "query depth"
    Magnitude => "time precision"
  }
}

///|
fn format_bound_number(value : Double) -> String {
  if value.is_nan() || value.is_inf() || value >= 1.0e15 || value <= -1.0e15 {
    value.to_string()
  } else {
    value.ceil().to_int64().to_string()
  }
}

///|
fn format_ratio(measured : Double, limit : Double) -> String? {
  if measured.is_nan() ||
    measured.is_inf() ||
    limit.is_nan() ||
    limit.is_inf() ||
    limit <= 0.0 {
    return None
  }
  let ratio = measured / limit
  if !(ratio >= 1.0 && ratio < 1000.0) {
    return None
  }
  let tenths = (ratio * 10.0).round().to_int64()
  let whole = tenths / 10L
  let frac = tenths % 10L
  Some("\{whole}.\{frac}x")
}

///|
fn format_expansion_message(
  subject : String,
  detail : ExpansionDetail,
) -> String {
  let layer_label = match detail.layer {
    Some(layer) =>
      if layer.has_prefix("#") {
        Some("layer \{layer}")
      } else {
        Some("layer \"\{layer}\"")
      }
    None => None
  }
  let target = match (detail.section, layer_label) {
    (Some(section), Some(layer)) => "section \"\{section}\" (\{layer})"
    (Some(section), None) => "section \"\{section}\""
    (None, Some(layer)) => layer
    (None, None) => subject
  }
  let metric = expansion_metric_label(detail.metric)
  let limit_text = format_bound_number(detail.limit)
  let detail_text = match detail.measured {
    Some(measured) => {
      let measured_text = format_bound_number(measured)
      match format_ratio(measured, detail.limit) {
        Some(ratio) =>
          "\{metric}: \{measured_text}, limit \{limit_text}, \{ratio}"
        None => "\{metric}: \{measured_text}, limit \{limit_text}"
      }
    }
    None => "\{metric} overflow, limit \{limit_text}"
  }
  "\{target} exceeds the query expansion limit (\{detail_text})"
}

///|
/// What the author reads; a mistake's position is reported separately.
pub fn SourceProblem::message(self : SourceProblem) -> String {
  match self {
    Mistake(_, message) | Internal(message) => message
    OverLimit(limit) =>
      match limit {
        Length => "playback source exceeds 8192 characters"
        Nesting(depth) => "source exceeds nesting depth \{depth}"
        ConstructionWork(at) =>
          "position \{at}: score construction exceeds \{CONSTRUCTION_LIMIT} work units"
        ScoreCapacity(at) =>
          "position \{at}: compiled score exceeds slot capacity"
        PatternExpansion(detail) =>
          format_expansion_message("playback source", detail)
        ArrangementExpansion(detail) =>
          format_expansion_message("playback arrangement", detail)
        EntryPeriod =>
          "pattern repeats only after more than \{@pattern.MAX_PERIOD} cycles"
        Occurrences =>
          "playback arrangement exceeds \{PLAYBACK_OCCURRENCE_LIMIT} occurrences"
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
    Mistake(at, message) => logger <+ "position \{at}: \{message}"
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
  logger <+ "position \{self.at}: \{self.detail}"
}

///|
pub extend SourceWarning with Show::{to_string}
