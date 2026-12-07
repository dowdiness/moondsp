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
/// Kept safely below `Int64::max_value / FASTEST_SCALE` (~1.0e8, where
/// `FASTEST_SCALE = 92,160,000,000` at 384 kHz) so `Rational` operations on
/// clock-scaled block boundaries (`9.216e10 * 1.0e7 = 9.216e17 < 9.223e18`)
/// cannot overflow `Int64` into negative denominators.
const PLAYBACK_MAGNITUDE_LIMIT : Double = 1.0e7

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
/// Whether `doc` can be lowered without exponential expansion or excessive
/// recursion depth. Evaluated at zero query width so dense-in-time patterns
/// remain parseable while DAGs that expand entries exponentially (such as
/// `let b = a + a; ...`) or nest too deeply are rejected before lowering.
fn doc_lowerable(doc : ScoreDoc) -> Bool {
  query_affordable(doc.query_cost(0.0))
}

///|
/// Whether `queries` queries of what `cost` bounds fit one block of playback.
fn fits_block(cost : @pattern.QueryCost, queries~ : Double = 1.0) -> Bool {
  cost.events * queries <= PLAYBACK_EVENT_LIMIT &&
  cost.work * queries <= PLAYBACK_WORK_LIMIT &&
  query_affordable(cost)
}

///|
/// The most occurrences, fills included, a playable song may have.
const PLAYBACK_OCCURRENCE_LIMIT : Int32 = 128

///|
/// A source the player it was admitted for can afford. Only
/// `PlaySource::admit` makes one.
priv struct AdmittedSource {
  source : PlaySource
  playable : Playable
}

///|
/// This source, admitted for blocks `window` long, or why one query of such a
/// block could cost more than playback affords. Each document is costed as
/// `pattern` lowers it, before it is lowered.
fn PlaySource::admit(
  self : PlaySource,
  window : @pattern.QueryWindow,
) -> AdmittedSource raise SourceProblem {
  let width = window.span().to_double()
  match self.body {
    Pattern(doc) =>
      if !fits_block(doc.query_cost(width)) {
        raise OverLimit(PatternExpansion)
      }
    Arrangement(song, repeating) => admit_arrangement(song, repeating, width)
  }
  let material : AdmittedMaterial = match self.lower() {
    Pattern(snapshot) => {
      guard snapshot.looping() is Some(looping) else {
        raise OverLimit(EntryPeriod)
      }
      Loop(looping)
    }
    Song(song, repeat) => Song(song, repeat)
  }
  {
    source: self,
    playable: {
      material,
      bpm: self.bpm(),
      window,
      outline: self.outline,
      declarations: self.declarations,
    },
  }
}

///|
/// A block query of a song queries each occurrence it overlaps, so every
/// section must fit as many times as a block can overlap occurrences.
fn admit_arrangement(
  song : @song.Song[ScoreDoc],
  repeating : Bool,
  width : Double,
) -> Unit raise SourceProblem {
  let occurrences = song.occurrences()
  guard occurrences.length() <= PLAYBACK_OCCURRENCE_LIMIT else {
    raise OverLimit(Occurrences)
  }
  let costs = []
  let mut minimum_length = song.duration().to_double()
  let mut maximum_overlap = 0
  for occurrence in occurrences {
    for layer in occurrence.section().layers() {
      let cost = layer.content().query_cost(width)
      guard fits_block(cost) else { raise OverLimit(PatternExpansion) }
      costs.push(cost)
    }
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
  ((width / minimum_length).ceil() + 2.0)).min(occurrences.length().to_double())
  let queries = parts * (if repeating { 2.0 } else { 1.0 })
  for cost in costs {
    guard fits_block(cost, queries~) else {
      raise OverLimit(ArrangementExpansion)
    }
  }
}
