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
const INT64_MAX : Int64 = 9223372036854775807L

///|
fn gcd_i64(a : Int64, b : Int64) -> Int64 {
  for x = a, y = b; y != 0L; {
    continue y, x % y
  } nobreak {
    x
  }
}

///|
fn checked_mul_i64(a : Int64, b : Int64) -> Int64? {
  guard a >= 0L && b >= 0L else { return None }
  if a != 0L && b > INT64_MAX / a {
    None
  } else {
    Some(a * b)
  }
}

///|
fn checked_add_i64(a : Int64, b : Int64) -> Int64? {
  guard a >= 0L && b >= 0L else { return None }
  if a > INT64_MAX - b {
    None
  } else {
    Some(a + b)
  }
}

///|
fn checked_lcm_i64(a : Int64, b : Int64) -> Int64? {
  guard a > 0L && b > 0L else { return None }
  checked_mul_i64(a / gcd_i64(a, b), b)
}

///|
/// Checked addition of non-negative rationals; returns `None` if any
/// intermediate or resulting `Int64` part of `Rational::add` would overflow.
fn checked_add_rational(
  a : @pattern.Rational,
  b : @pattern.Rational,
) -> @pattern.Rational? {
  guard a.num >= 0L && a.den > 0L && b.num >= 0L && b.den > 0L else {
    return None
  }
  if b.num == 0L {
    return Some(a)
  }
  if a.num == 0L {
    return Some(b)
  }
  let common = gcd_i64(a.den, b.den)
  let a_den_reduced = a.den / common
  let b_den_reduced = b.den / common
  guard checked_mul_i64(a.num, b_den_reduced) is Some(lhs) &&
    checked_mul_i64(b.num, a_den_reduced) is Some(rhs) &&
    checked_add_i64(lhs, rhs) is Some(num) else {
    return None
  }
  let cancel = gcd_i64(num, common)
  guard checked_mul_i64(a_den_reduced, b.den / cancel) is Some(den) else {
    return None
  }
  Some(@pattern.Rational(num / cancel, den))
}

///|
/// Checked subtraction `a - b` for non-negative rationals with `a >= b`.
fn checked_sub_rational(
  a : @pattern.Rational,
  b : @pattern.Rational,
) -> @pattern.Rational? {
  guard a.num >= 0L && a.den > 0L && b.num >= 0L && b.den > 0L && a >= b else {
    return None
  }
  if b.num == 0L {
    return Some(a)
  }
  let common = gcd_i64(a.den, b.den)
  let a_den_reduced = a.den / common
  let b_den_reduced = b.den / common
  guard checked_mul_i64(a.num, b_den_reduced) is Some(lhs) &&
    checked_mul_i64(b.num, a_den_reduced) is Some(rhs) else {
    return None
  }
  let num = lhs - rhs
  if num == 0L {
    return Some(@pattern.Rational::from_int(0))
  }
  let cancel = gcd_i64(num, common)
  guard checked_mul_i64(a_den_reduced, b.den / cancel) is Some(den) else {
    return None
  }
  Some(@pattern.Rational(num / cancel, den))
}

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
      warnings: self.warnings,
    },
  }
}

///|
/// A block query of a song queries each occurrence it overlaps, so every
/// section must fit as many times as a block can overlap occurrences, and
/// fractional arrangement positions (starts, ends, duration, and denominator
/// LCM) must keep exact-time arithmetic within `PLAYBACK_MAGNITUDE_LIMIT`.
fn admit_arrangement(
  song : @song.Song[ScoreDoc],
  repeating : Bool,
  width : Double,
) -> Unit raise SourceProblem {
  let occurrences = song.occurrences()
  guard occurrences.length() <= PLAYBACK_OCCURRENCE_LIMIT else {
    raise OverLimit(Occurrences)
  }
  let duration = song.duration()
  guard duration.num > 0L &&
    duration.den > 0L &&
    duration.den.to_double() <= PLAYBACK_MAGNITUDE_LIMIT &&
    (duration.den == 1L || duration.num.to_double() <= PLAYBACK_MAGNITUDE_LIMIT) else {
    raise OverLimit(ArrangementExpansion)
  }
  let mut lcm_den = duration.den
  let costs = []
  let mut minimum_length = duration.to_double()
  let mut maximum_overlap = 0
  for occurrence in occurrences {
    let start = occurrence.start()
    let end_ = occurrence.end_()
    let length = occurrence.section().length_cycles()
    let rate = occurrence.section().rate().factor()
    guard start.num >= 0L &&
      start.den > 0L &&
      end_.num > 0L &&
      end_.den > 0L &&
      length.num > 0L &&
      length.den > 0L &&
      rate.num > 0L &&
      rate.den > 0L else {
      raise OverLimit(ArrangementExpansion)
    }
    guard checked_lcm_i64(lcm_den, start.den) is Some(next_lcm) &&
      checked_lcm_i64(next_lcm, end_.den) is Some(next_lcm) &&
      checked_lcm_i64(next_lcm, length.den) is Some(next_lcm) &&
      next_lcm.to_double() <= PLAYBACK_MAGNITUDE_LIMIT else {
      raise OverLimit(ArrangementExpansion)
    }
    lcm_den = next_lcm
    let start_den = start.den.to_double()
    let end_den = end_.den.to_double()
    let rate_growth = rate.num.max(rate.den).to_double()
    let mut position_growth = start_den.max(end_den)
    if start.den > 1L {
      position_growth = position_growth
        .max(start.num.to_double())
        .max((end_.to_double() + width + 1.0) * start_den)
    }
    if end_.den > 1L {
      position_growth = position_growth.max(end_.num.to_double())
    }
    guard position_growth * rate_growth <= PLAYBACK_MAGNITUDE_LIMIT else {
      raise OverLimit(ArrangementExpansion)
    }
    for layer in occurrence.section().layers() {
      let cost = layer.content().query_cost(width)
      guard fits_block(cost) else { raise OverLimit(PatternExpansion) }
      guard cost.magnitude * rate_growth * position_growth <=
        PLAYBACK_MAGNITUDE_LIMIT else {
        raise OverLimit(ArrangementExpansion)
      }
      costs.push(cost)
    }
    minimum_length = minimum_length.min(length.to_double())
    let mut overlap = 0
    for other in occurrences {
      if other.start() <= occurrence.start() &&
        occurrence.start() < other.end_() {
        overlap += 1
      }
    }
    maximum_overlap = maximum_overlap.max(overlap)
  }
  let arrangement_growth = if lcm_den > 1L {
    lcm_den
    .to_double()
    .max((duration.to_double() + width + 1.0) * lcm_den.to_double())
  } else {
    1.0
  }
  guard arrangement_growth <= PLAYBACK_MAGNITUDE_LIMIT else {
    raise OverLimit(ArrangementExpansion)
  }
  // Interval graphs can be partitioned into maximum_overlap disjoint tracks.
  // Each track contributes at most ceil(width/min_length)+2 intersected parts.
  // The extra boundary allowance is conservative under Double rounding too.
  let parts = (maximum_overlap.to_double() *
  ((width / minimum_length).ceil() + 2.0)).min(occurrences.length().to_double())
  let queries = parts * (if repeating { 2.0 } else { 1.0 })
  for cost in costs {
    guard fits_block(cost, queries~) &&
      cost.magnitude * arrangement_growth <= PLAYBACK_MAGNITUDE_LIMIT else {
      raise OverLimit(ArrangementExpansion)
    }
  }
}
