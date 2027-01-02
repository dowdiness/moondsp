///|
/// Deterministic, bounded harmonic progression planning for chord sequences.
///
/// Selects a concrete ascending MIDI voicing for each step in a progression
/// under explicit range, spacing, bass, and top-note constraints, using either
/// independent per-step voicing or greedy sequential voice leading.

///|
/// Default voicing range when no `.range(...)` is specified (`C3..C5`).
pub impl Default for PitchRange with fn default() -> PitchRange {
  {
    low: @pitch.MidiNote::assume_valid(48),
    high: @pitch.MidiNote::assume_valid(72),
  }
}

///|
/// Default bassline register when no range is specified (`E1..G2`).
pub fn PitchRange::bass_default() -> PitchRange {
  {
    low: @pitch.MidiNote::assume_valid(28),
    high: @pitch.MidiNote::assume_valid(43),
  }
}

///|
/// Constraint on the highest sounding pitch of a voicing.
#derive(Eq, Debug)
pub(all) enum TopConstraint {
  /// Exact highest MIDI pitch (e.g. `D4`).
  Pitch(@pitch.MidiNote)
  /// Highest pitch class in any octave (e.g. `D`).
  Class(PitchClass)
}

///|
/// Constraint on the lowest sounding pitch of a voicing.
#derive(Eq, Debug)
pub(all) enum BassConstraint {
  /// Lowest sounding pitch must be the chord's harmonic root.
  Root
  /// Lowest sounding pitch must have this pitch class.
  Class(PitchClass)
  /// Omit the chord's root from the upper voicing (when at least 4 chord tones
  /// are present) and leave root/slash bass realization to a dedicated bass role.
  Rootless
}

///|
/// Voicing constraints shared across a progression.
#derive(Eq, Debug)
pub struct VoicingConstraints {
  range : PitchRange
  spacing : Spacing
  bass : BassConstraint?
  top : TopConstraint?
}

///|
/// Construct voicing constraints with sensible defaults (`Close` spacing,
/// unconstrained bass and top note).
pub fn VoicingConstraints::VoicingConstraints(
  range~ : PitchRange = Default::default(),
  spacing~ : Spacing = Close,
  bass? : BassConstraint,
  top? : TopConstraint,
) -> VoicingConstraints {
  { range, spacing, bass, top, }
}

///|
/// How consecutive steps in a progression relate during voicing selection.
#derive(Eq, Debug)
pub(all) enum VoiceLeadingMode {
  /// Choose each step independently (closest to the center of `range`).
  Independent
  /// Greedy sequential voice leading minimizing total semitone displacement.
  Nearest
  /// Greedy sequential voice leading prioritizing retained common tones first,
  /// then minimizing displacement.
  CommonTone
}

///|
/// One harmonic step in a progression.
#derive(Eq, Debug)
pub(all) enum HarmonicStep {
  /// A named chord whose voicing is chosen under constraints.
  Named(Chord)
  /// An explicitly authored voicing: validated against constraints, never revoiced.
  Explicit(Voicing)
}

///|
/// Hard bounds on progression planning work.
#valtype
#derive(Eq, Debug)
pub struct PlanBudget {
  max_steps : Int32
  max_candidates_per_step : Int32
  max_total_evaluations : Int32
}

///|
/// Construct a planning budget with default bounds (1024 steps, 1024 candidates
/// per step, 1,048,576 total candidate evaluations).
pub fn PlanBudget::PlanBudget(
  max_steps~ : Int32 = 1024,
  max_candidates_per_step~ : Int32 = 1024,
  max_total_evaluations~ : Int32 = 1048576,
) -> PlanBudget {
  { max_steps, max_candidates_per_step, max_total_evaluations, }
}

///|
/// Planning statistics for budget accounting and diagnostics.
#valtype
#derive(Eq, Debug)
pub struct PlanStats {
  steps : Int32
  evaluations : Int32
}

///|
/// Cause of a progression planning failure at a specific step.
#derive(Eq, Debug)
pub(all) enum PlanErrorKind {
  VoicingRequest(VoicingRequestError)
  NoVoicingInRange(Chord)
  ConflictingBass(chord_bass~ : PitchClass, requested~ : PitchClass)
  ExplicitOutOfRange
  ExplicitTopMismatch
  ExplicitBassMismatch
  ExplicitHasNoRoot
  NoBassInRange(PitchClass)
  BudgetExceeded(String)
}

///|
/// Why a progression could not be planned, paired with its zero-based step index.
#derive(Eq, Debug)
pub(all) suberror ProgressionPlanError {
  ProgressionPlanError(step~ : Int32, kind~ : PlanErrorKind)
}

///|
pub impl Show for VoicingRequestError with fn output(self, logger) {
  let msg = match self {
    BassNotAChordTone(_) => "requested bass is not a tone of this chord"
    OmitNotAChordTone(_) => "omitted tone is not a tone of this chord"
    BassOmitted(_) => "requested bass cannot also be omitted"
    TooFewTonesForDrop2 =>
      "drop2 spacing requires at least three sounding chord tones"
  }
  logger.write_string(msg)
}

///|
pub impl Show for PlanErrorKind with fn output(self, logger) {
  match self {
    VoicingRequest(detail) => Show::output(detail, logger)
    NoVoicingInRange(_) =>
      logger.write_string(
        "no voicing fits the requested range, bass, and top constraints",
      )
    ConflictingBass(..) =>
      logger.write_string("slash-chord bass conflicts with .bass() constraint")
    ExplicitOutOfRange =>
      logger.write_string("explicit voicing lies outside .range() constraint")
    ExplicitTopMismatch =>
      logger.write_string("explicit voicing does not match .top() constraint")
    ExplicitBassMismatch =>
      logger.write_string("explicit voicing does not match .bass() constraint")
    ExplicitHasNoRoot =>
      logger.write_string(
        ".bass(\"root\") cannot infer a harmonic root for an explicit {...} voicing",
      )
    NoBassInRange(_) =>
      logger.write_string(
        "no bass pitch for this chord fits the requested range",
      )
    BudgetExceeded(detail) => logger.write_string(detail)
  }
}

///|
pub impl Show for ProgressionPlanError with fn output(self, logger) {
  let ProgressionPlanError(kind~, ..) = self
  Show::output(kind, logger)
}

///|
/// Zero-based step index where planning failed.
pub fn ProgressionPlanError::step(self : ProgressionPlanError) -> Int32 {
  let ProgressionPlanError(step~, ..) = self
  step
}

///|
fn matches_top(voicing : Voicing, top : TopConstraint) -> Bool {
  let highest = voicing.highest()
  match top {
    Pitch(note) => highest == note
    Class(pc) => PitchClass::of_note(highest) == pc
  }
}

///|
fn validate_explicit(
  step_idx : Int32,
  voicing : Voicing,
  constraints : VoicingConstraints,
) -> Unit raise ProgressionPlanError {
  let lowest = voicing.lowest()
  let highest = voicing.highest()
  if lowest < constraints.range.low || highest > constraints.range.high {
    raise ProgressionPlanError(step=step_idx, kind=ExplicitOutOfRange)
  }
  if constraints.top is Some(top) && !matches_top(voicing, top) {
    raise ProgressionPlanError(step=step_idx, kind=ExplicitTopMismatch)
  }
  match constraints.bass {
    None | Some(Rootless) => ()
    Some(Root) =>
      raise ProgressionPlanError(step=step_idx, kind=ExplicitHasNoRoot)
    Some(Class(pc)) =>
      if PitchClass::of_note(lowest) != pc {
        raise ProgressionPlanError(step=step_idx, kind=ExplicitBassMismatch)
      }
  }
}

///|
/// Pick the candidate whose mean MIDI pitch is closest to the midpoint of
/// `range`. Ties break deterministically in candidate generation order.
fn pick_center_voicing(
  candidates : ArrayView[Voicing],
  range : PitchRange,
) -> Voicing {
  // Compare |2 * mean(pitches) - (low + high)| = |2 * sum - len * (low + high)| / len
  // using exact scaled integer arithmetic (cross-multiplied by len) to avoid
  // floating-point ambiguity.
  let two_mid = range.low.number + range.high.number
  let mut best = candidates[0]
  let mut best_num = 0
  let mut best_den = 1
  for i, candidate in candidates {
    let pitches = candidate.pitches()
    let len = pitches.length()
    let sum = pitches.iter().fold(init=0, (acc, p) => acc + p.number)
    let diff = (2 * sum - len * two_mid).abs()
    if i == 0 || diff * best_den < best_num * len {
      best = candidate
      best_num = diff
      best_den = len
    }
  }
  best
}

///|
/// Common-tone-first cost: heavily reward retained pitches (`Keep`), then
/// minimize total semitone displacement.
fn common_tone_cost(t : Transition) -> Int32 {
  let kept = t.moves.iter().filter(m => m is Keep(_)).count()
  t.displacement - kept * 1000
}

///|
/// Plan a deterministic voicing sequence for `steps` under `constraints` and
/// `mode`, enforcing `budget`.
pub fn plan_progression(
  steps : ArrayView[HarmonicStep],
  constraints : VoicingConstraints,
  mode : VoiceLeadingMode,
  budget~ : PlanBudget = PlanBudget(),
) -> (Array[Voicing], PlanStats) raise ProgressionPlanError {
  if steps.length() > budget.max_steps {
    raise ProgressionPlanError(
      step=budget.max_steps,
      kind=BudgetExceeded(
        "chord progression exceeds step limit (\{budget.max_steps})",
      ),
    )
  }
  let realized : Array[Voicing] = Array(capacity=steps.length())
  let mut evaluations = 0
  let mut prev : Voicing? = None
  for step_idx, step in steps {
    match step {
      Explicit(voicing) => {
        validate_explicit(step_idx, voicing, constraints)
        realized.push(voicing)
        prev = Some(voicing)
      }
      Named(chord) => {
        let (target_chord, bass_pc, omit_pc) : (Chord, PitchClass?, PitchClass?) = match
          (chord.bass, constraints.bass) {
          (_, Some(Rootless)) => {
            let upper = chord.without_bass()
            let omit : PitchClass? = if upper
              .pitch_set()
              .remove(upper.root)
              .count() >=
              3 {
              Some(upper.root)
            } else {
              None
            }
            (upper, None, omit)
          }
          (Some(cb), Some(Root)) if cb != chord.root =>
            raise ProgressionPlanError(
              step=step_idx,
              kind=ConflictingBass(chord_bass=cb, requested=chord.root),
            )
          (Some(cb), Some(Class(rb))) if cb != rb =>
            raise ProgressionPlanError(
              step=step_idx,
              kind=ConflictingBass(chord_bass=cb, requested=rb),
            )
          (Some(cb), Some(Root) | Some(Class(_)) | None) =>
            (chord, Some(cb), None)
          (None, Some(Root)) => (chord, Some(chord.root), None)
          (None, Some(Class(rb))) => (chord, Some(rb), None)
          (None, None) => (chord, None, None)
        }
        let raw_candidates = target_chord.voicings(
          constraints.range,
          bass?=bass_pc,
          omit?=omit_pc,
          spacing=constraints.spacing,
        ) catch {
          err =>
            raise ProgressionPlanError(step=step_idx, kind=VoicingRequest(err))
        }
        let candidates = match constraints.top {
          None => raw_candidates
          Some(top) => raw_candidates.filter(v => matches_top(v, top))
        }
        if candidates.is_empty() {
          raise ProgressionPlanError(
            step=step_idx,
            kind=NoVoicingInRange(chord),
          )
        }
        if candidates.length() > budget.max_candidates_per_step {
          raise ProgressionPlanError(
            step=step_idx,
            kind=BudgetExceeded(
              "chord voicing candidates exceed per-step limit (\{budget.max_candidates_per_step})",
            ),
          )
        }
        evaluations += candidates.length()
        if evaluations > budget.max_total_evaluations {
          raise ProgressionPlanError(
            step=step_idx,
            kind=BudgetExceeded(
              "chord voicing planning exceeded evaluation budget (\{budget.max_total_evaluations})",
            ),
          )
        }
        let chosen = match (mode, prev) {
          (Independent, _) | (_, None) =>
            pick_center_voicing(candidates, constraints.range)
          (Nearest | CommonTone, Some(previous)) => {
            let transition = match mode {
              CommonTone => previous.lead_to(candidates, cost=common_tone_cost)
              _ => previous.lead_to(candidates)
            }
            match transition {
              Some(t) => t.target
              None => abort("unreachable: candidates is non-empty")
            }
          }
        }
        realized.push(chosen)
        prev = Some(chosen)
      }
    }
  }
  (realized, { steps: steps.length(), evaluations, })
}

///|
/// Effective harmonic bass pitch class for a step:
/// - `Named(chord)` uses the slash bass when present, otherwise the chord root.
/// - `Explicit(voicing)` uses the pitch class of the lowest sounding pitch.
pub fn HarmonicStep::effective_bass(self : HarmonicStep) -> PitchClass {
  match self {
    Named(chord) => chord.bass.unwrap_or(chord.root)
    Explicit(voicing) => PitchClass::of_note(voicing.lowest())
  }
}

///|
/// Place `pc` inside `range` as close as possible to `previous` (or nearest
/// to the midpoint of `range` when `previous` is `None`).
/// Ties break deterministically downward. Returns `None` if no instance of
/// `pc` lies within `range`.
pub fn place_bass_in_range(
  pc : PitchClass,
  range : PitchRange,
  previous? : @pitch.MidiNote,
) -> @pitch.MidiNote? {
  let two_target = match previous {
    Some(prev) => prev.number * 2
    None => range.low.number + range.high.number
  }
  let mut best : @pitch.MidiNote? = None
  let mut best_dist : Int32 = 0
  for octave = -1; octave <= 9; octave = octave + 1 {
    let candidate = pc.in_octave(octave) catch { _ => continue }
    guard candidate >= range.low && candidate <= range.high else { continue }
    let dist = (candidate.number * 2 - two_target).abs()
    match best {
      None => {
        best = Some(candidate)
        best_dist = dist
      }
      Some(_) if dist < best_dist => {
        best = Some(candidate)
        best_dist = dist
      }
      Some(_) => ()
    }
  }
  best
}

///|
/// Plan a smooth bassline across `steps` using greedy 1-step nearest placement
/// in `range`. Independent of upper-voicing chord-tone constraints, so
/// non-chord-tone slash chords such as `C/B` always resolve to their bass.
pub fn plan_bassline(
  steps : ArrayView[HarmonicStep],
  range~ : PitchRange = PitchRange::bass_default(),
) -> Array[@pitch.MidiNote] raise ProgressionPlanError {
  let notes : Array[@pitch.MidiNote] = Array(capacity=steps.length())
  for step_idx, step in steps; prev = (None : @pitch.MidiNote?) {
    let pc = step.effective_bass()
    guard place_bass_in_range(pc, range, previous?=prev) is Some(note) else {
      raise ProgressionPlanError(step=step_idx, kind=NoBassInRange(pc))
    }
    notes.push(note)
    continue Some(note)
  }
  notes
}
