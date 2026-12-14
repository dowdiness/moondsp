///|
fn p_note(n : Int32) -> @pitch.MidiNote {
  @pitch.MidiNote::assume_valid(n)
}

///|
fn p_pc(n : Int32) -> @harmony.PitchClass {
  @harmony.PitchClass(n)
}

///|
fn p_range(low : Int32, high : Int32) -> @harmony.PitchRange {
  @harmony.PitchRange(p_note(low), p_note(high)) catch {
    _ => abort("invalid test pitch range")
  }
}

///|
fn p_pitches(voicings : Array[@harmony.Voicing]) -> Array[Array[Int32]] {
  voicings.map(v => v.pitches().map(p => p.number()))
}

///|
fn plan_error(
  steps : ArrayView[@harmony.HarmonicStep],
  constraints : @harmony.VoicingConstraints,
  mode : @harmony.VoiceLeadingMode,
  budget~ : @harmony.PlanBudget = @harmony.PlanBudget(),
) -> @harmony.ProgressionPlanError? {
  try @harmony.plan_progression(steps, constraints, mode, budget~) catch {
    err => Some(err)
  } noraise {
    _ => None
  }
}

///|
test "plan_progression: Cm9 -> Bmaj9 with explicit start reproduces 3-semitone displacement" {
  let start = @harmony.Voicing([51, 55, 58, 60, 62].map(p_note))
  let bmaj9 = @harmony.Chord(p_pc(11), Major9)
  let constraints = @harmony.VoicingConstraints(range=p_range(48, 74))
  let (realized, stats) = @harmony.plan_progression(
    [Explicit(start), Named(bmaj9)],
    constraints,
    Nearest,
  )
  @debug.assert_eq(p_pitches(realized), [
    [51, 55, 58, 60, 62],
    [51, 54, 58, 59, 61],
  ])
  @debug.assert_eq(realized[0].transition_to(realized[1]).displacement, 3)
  @debug.assert_eq(stats.steps, 2)
}

///|
test "plan_progression: Cm9 -> Bmaj9 automatic center anchor in C3..D5" {
  let cm9 = @harmony.Chord(p_pc(0), Minor9)
  let bmaj9 = @harmony.Chord(p_pc(11), Major9)
  let constraints = @harmony.VoicingConstraints(range=p_range(48, 74))
  let (realized, _) = @harmony.plan_progression(
    [Named(cm9), Named(bmaj9)],
    constraints,
    Nearest,
  )
  // C3..D5 (48..74) midpoint is 61.0; [58,60,62,63,67] has mean 62.0 (closest).
  @debug.assert_eq(p_pitches(realized), [
    [58, 60, 62, 63, 67],
    [58, 59, 61, 63, 66],
  ])
  @debug.assert_eq(realized[0].transition_to(realized[1]).displacement, 3)
}

///|
test "plan_progression: D-top-note progression locks highest pitch to D4" {
  let cm9 = @harmony.Chord(p_pc(0), Minor9)
  let abmaj7_sharp11 = @harmony.Chord(p_pc(8), Major7, modifiers=[
    Alter(Sharp11),
  ])
  let ebmaj7 = @harmony.Chord(p_pc(3), Major7)
  let fm6 = @harmony.Chord(p_pc(5), Minor6)
  let constraints = @harmony.VoicingConstraints(
    range=p_range(48, 74),
    top=Pitch(p_note(62)),
  )
  let (realized, _) = @harmony.plan_progression(
    [Named(cm9), Named(abmaj7_sharp11), Named(ebmaj7), Named(fm6)],
    constraints,
    Nearest,
  )
  @debug.assert_eq(p_pitches(realized), [
    [51, 55, 58, 60, 62],
    [51, 55, 56, 60, 62],
    [51, 55, 58, 62],
    [53, 56, 60, 62],
  ])
}

///|
test "plan_progression: Explicit voicing validation and non-revoicing" {
  let wide = @harmony.Voicing([48, 55, 64, 72].map(p_note))
  let drop2_constraints = @harmony.VoicingConstraints(
    range=p_range(48, 74),
    spacing=Drop2,
  )
  let (ok, _) = @harmony.plan_progression(
    [Explicit(wide)],
    drop2_constraints,
    Nearest,
  )
  @debug.assert_eq(p_pitches(ok), [[48, 55, 64, 72]])

  let out_of_range = @harmony.Voicing([36, 51, 55, 58, 62].map(p_note))
  assert_true(
    plan_error(
      [Explicit(out_of_range)],
      @harmony.VoicingConstraints(range=p_range(48, 74)),
      Nearest,
    )
    is Some(ProgressionPlanError(step=0, kind=ExplicitOutOfRange)),
  )
  assert_true(
    plan_error(
      [Explicit(wide)],
      @harmony.VoicingConstraints(range=p_range(48, 74), bass=Root),
      Nearest,
    )
    is Some(ProgressionPlanError(step=0, kind=ExplicitHasNoRoot)),
  )
}

///|
test "plan_progression: slash bass conflict and budget errors" {
  let cm9_on_g = @harmony.Chord(p_pc(0), Minor9, bass=p_pc(7))
  assert_true(
    plan_error(
      [Named(cm9_on_g)],
      @harmony.VoicingConstraints(range=p_range(36, 84), bass=Root),
      Nearest,
    )
    is Some(ProgressionPlanError(step=0, kind=ConflictingBass(..))),
  )

  let matched = @harmony.plan_progression(
    [Named(cm9_on_g)],
    @harmony.VoicingConstraints(range=p_range(36, 84), bass=Class(p_pc(7))),
    Nearest,
  )
  @debug.assert_eq(matched.0[0].pitches()[0].number() % 12, 7)

  let cmaj9 = @harmony.Chord(p_pc(0), Major9)
  assert_true(
    plan_error(
      [Named(cmaj9)],
      @harmony.VoicingConstraints(range=p_range(60, 62)),
      Nearest,
    )
    is Some(ProgressionPlanError(step=0, kind=NoVoicingInRange(_))),
  )

  let v = @harmony.Voicing([48, 52, 55].map(p_note))
  assert_true(
    plan_error(
      [Explicit(v), Explicit(v), Explicit(v)],
      @harmony.VoicingConstraints(range=p_range(48, 74)),
      Nearest,
      budget=@harmony.PlanBudget(max_steps=2),
    )
    is Some(ProgressionPlanError(kind=BudgetExceeded(_), ..)),
  )
}
