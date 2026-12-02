///|
/// The work one block query may do: one third of a 2.667 ms quantum, at
/// 250 ns per counted unit measured in a Chromium AudioWorklet
/// (docs/performance/2026-11-27-playback-admission-sequences.md).
const PLAYBACK_WORK_LIMIT : Double = 3500.0

///|
const PLAYBACK_EVENT_LIMIT : Double = 256.0

///|
/// Query calls nested in one another.
const PLAYBACK_DEPTH_LIMIT : Int32 = 64

///|
/// How far exact times may grow before their 64-bit parts could overflow.
const PLAYBACK_MAGNITUDE_LIMIT : Double = 1.0e9

///|
/// Whether one query of what `cost` bounds can run within a block: its work,
/// call depth and exact-time growth fit. How many events it may return is
/// up to whoever reads them.
fn query_affordable(cost : @pattern.QueryCost) -> Bool {
  cost.work <= PLAYBACK_WORK_LIMIT &&
  cost.depth <= PLAYBACK_DEPTH_LIMIT &&
  cost.magnitude <= PLAYBACK_MAGNITUDE_LIMIT
}

///|
/// Whether one query of what `cost` bounds fits one block of playback.
fn fits_block(cost : @pattern.QueryCost) -> Bool {
  cost.events <= PLAYBACK_EVENT_LIMIT && query_affordable(cost)
}

///|
/// The pre-scan only bounds lexical size/depth; syntax still belongs to Parser.
fn check_playback_source_size(input : String) -> Unit raise SourceProblem {
  guard input.length() <= 8192 else { raise OverLimit(Length) }
  let mut depth = 0
  let mut quoted_depth = 0
  let mut quoted = false
  let mut index = 0
  while index < input.length() {
    let unit = input[index]
    if !quoted && unit == '/' {
      match mini_comment_end(input, index) {
        Some(end_) => {
          index = end_
          continue
        }
        None =>
          if index + 1 < input.length() && input[index + 1] == '*' {
            raise Mistake(index, "unterminated block comment")
          }
      }
    }
    if unit == '"' {
      quoted = !quoted
      quoted_depth = 0
    } else {
      match unit {
        '(' | '[' => if quoted { quoted_depth += 1 } else { depth += 1 }
        ')' | ']' =>
          if quoted {
            quoted_depth = (quoted_depth - 1).max(0)
          } else {
            depth = (depth - 1).max(0)
          }
        _ => ()
      }
    }
    guard depth + quoted_depth <= 32 else { raise OverLimit(Nesting(32)) }
    index += 1
  }
}

///|
/// What the player's longest block may query. Each finished document is
/// admitted by the cost `pattern` gives it, before it is lowered.
priv struct PlaybackAdmission {
  width : Double
  /// The cost of one query of each section, by its id.
  sections : Map[String, @pattern.QueryCost]
}

///|
fn PlaybackAdmission::PlaybackAdmission(width : Double) -> PlaybackAdmission {
  { width, sections: {}, }
}

///|
/// Refuses a pattern whose block query costs more than playback affords.
fn PlaybackAdmission::pattern(
  self : PlaybackAdmission,
  doc : ScoreDoc,
) -> Unit raise SourceProblem {
  guard fits_block(doc.query_cost(self.width)) else {
    raise OverLimit(PatternExpansion)
  }
}

///|
/// Refuses a section that no block could query once, and keeps its cost for
/// `arrangement`.
fn PlaybackAdmission::section(
  self : PlaybackAdmission,
  id : String,
  doc : ScoreDoc,
) -> Unit raise SourceProblem {
  let cost = doc.query_cost(self.width)
  guard fits_block(cost) else { raise OverLimit(PatternExpansion) }
  self.sections[id] = cost
}

///|
fn[C] PlaybackAdmission::arrangement(
  self : PlaybackAdmission,
  song : @song.Song[C],
  repeating : Bool,
) -> Unit raise SourceProblem {
  let occurrences = song.occurrences()
  guard occurrences is [first, ..] else { return }
  let mut minimum_length = first.section().length_cycles().to_double()
  let mut maximum_overlap = 0
  // `section` already refused any section whose depth or growth is too
  // large; only the costliest section's events and work multiply.
  let mut events = 0.0
  let mut work = 0.0
  for occurrence in occurrences {
    let cost = self.sections[occurrence.section().id().value()]
    events = events.max(cost.events)
    work = work.max(cost.work)
    minimum_length = minimum_length.min(
      occurrence.section().length_cycles().to_double(),
    )
    let mut overlap = 0
    for other in occurrences {
      if other.start() <= occurrence.start() &&
        occurrence.start() < other.end_() {
        overlap += 1
      }
    }
    maximum_overlap = maximum_overlap.max(overlap)
  }
  // Interval graphs can be partitioned into maximum_overlap disjoint tracks.
  // Each track contributes at most ceil(width/min_length)+2 intersected parts.
  // The extra boundary allowance is conservative under Double rounding too.
  let parts = (maximum_overlap.to_double() *
  ((self.width / minimum_length).ceil() + 2.0)).min(
    occurrences.length().to_double(),
  )
  let queries = parts * (if repeating { 2.0 } else { 1.0 })
  guard events * queries <= PLAYBACK_EVENT_LIMIT &&
    work * queries <= PLAYBACK_WORK_LIMIT else {
    raise OverLimit(ArrangementExpansion)
  }
}
