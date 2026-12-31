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
  voicings.map(v => v.pitches().map(p => p.number))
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
  @debug.assert_eq(matched.0[0].pitches()[0].number % 12, 7)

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

///|
test "at_wrapped: Euclidean octave wrapping and MIDI range bounds" {
  let c_maj = try! @harmony.Voicing([
    @pitch.MidiNote::assume_valid(60),
    @pitch.MidiNote::assume_valid(64),
    @pitch.MidiNote::assume_valid(67),
  ])
  @debug.assert_eq(c_maj.at_wrapped(0).map(n => n.number), Some(60))
  @debug.assert_eq(c_maj.at_wrapped(2).map(n => n.number), Some(67))
  @debug.assert_eq(c_maj.at_wrapped(3).map(n => n.number), Some(72))
  @debug.assert_eq(c_maj.at_wrapped(4).map(n => n.number), Some(76))
  @debug.assert_eq(c_maj.at_wrapped(-1).map(n => n.number), Some(55))
  @debug.assert_eq(c_maj.at_wrapped(-3).map(n => n.number), Some(48))
  @debug.assert_eq(c_maj.at_wrapped(-4).map(n => n.number), Some(43))
  @debug.assert_eq(c_maj.at_wrapped(40), None)
  @debug.assert_eq(c_maj.at_wrapped(-40), None)
}

///|
#derive(Debug, Shrink)
struct WrappedIndexCase {
  base : Int32
  size : Int32
  index : Int32
}

///|
impl @cqc.Arbitrary for WrappedIndexCase with fn arbitrary(size, rs) {
  let r0 : Int32 = @cqc.Arbitrary::arbitrary(size, rs)
  let r1 : Int32 = @cqc.Arbitrary::arbitrary(size, rs)
  let r2 : Int32 = @cqc.Arbitrary::arbitrary(size, rs)
  {
    base: (r0 & 0x7fffffff) % 36 + 36,
    size: (r1 & 0x7fffffff) % 4 + 2,
    index: (r2 & 0x7fffffff) % 15 - 7,
  }
}

///|
test "prop: at_wrapped is strictly monotonic, periodic by +12, and stays in pitch_set" {
  @qc.quick_check_fn(
    (case : WrappedIndexCase) => {
      // Build a strictly ascending voicing within one octave so k -> k+1 is monotonic.
      let pitches : Array[@pitch.MidiNote] = Array::makei(case.size, i => {
        @pitch.MidiNote::assume_valid(case.base + i * 2)
      })
      let voicing = try! @harmony.Voicing(pitches)
      let len = pitches.length()
      let set = voicing.pitch_set()
      match
        (voicing.at_wrapped(case.index), voicing.at_wrapped(case.index + len)) {
        (Some(a), Some(b)) => {
          let periodic = b.number == a.number + 12
          let in_set = set.contains(@harmony.PitchClass::of_note(a))
          let monotonic = match voicing.at_wrapped(case.index + 1) {
            Some(next) => a < next
            None => true
          }
          periodic && in_set && monotonic
        }
        _ => true
      }
    },
    max_success=200,
  )
}

///|
test "plan_bassline: handles non-chord-tone slash cliché C C/B Am Am/G smoothly" {
  let steps : Array[@harmony.HarmonicStep] = [
    Named(try! @harmony.Chord::parse("C")),
    Named(try! @harmony.Chord::parse("C/B")),
    Named(try! @harmony.Chord::parse("Am")),
    Named(try! @harmony.Chord::parse("Am/G")),
  ]
  let range = try! @harmony.PitchRange(
    @pitch.MidiNote::assume_valid(28),
    @pitch.MidiNote::assume_valid(43),
  )
  let bass = try! @harmony.plan_bassline(steps, range~)
  @debug.assert_eq(bass.map(n => n.number), [36, 35, 33, 31])
}

///|
test "plan_bassline: C -> B moves down 1 semitone, tritone ties break downward, explicit uses lowest" {
  let range = try! @harmony.PitchRange(
    @pitch.MidiNote::assume_valid(24),
    @pitch.MidiNote::assume_valid(48),
  )
  let cb = try! @harmony.plan_bassline(
    [
      Named(try! @harmony.Chord::parse("C")),
      Named(try! @harmony.Chord::parse("B")),
    ],
    range~,
  )
  @debug.assert_eq(cb.map(n => n.number), [36, 35])

  // Tritone from C2 (36): F#1 (30) vs F#2 (42) — equidistant 6 semitones, breaks downward to 30.
  let tritone = try! @harmony.plan_bassline(
    [
      Named(try! @harmony.Chord::parse("C")),
      Named(try! @harmony.Chord::parse("F#")),
    ],
    range~,
  )
  @debug.assert_eq(tritone.map(n => n.number), [36, 30])

  // Explicit voicing uses its lowest sounding pitch class (Eb3 = 51 -> Eb2 = 39).
  let explicit = try! @harmony.Voicing([
    @pitch.MidiNote::assume_valid(51),
    @pitch.MidiNote::assume_valid(55),
    @pitch.MidiNote::assume_valid(58),
  ])
  let exp_bass = try! @harmony.plan_bassline([Explicit(explicit)], range~)
  @debug.assert_eq(exp_bass.map(n => n.number), [39])
}

///|
test "plan_bassline: raises NoBassInRange when pitch class does not fit range" {
  let narrow = try! @harmony.PitchRange(
    @pitch.MidiNote::assume_valid(28),
    @pitch.MidiNote::assume_valid(29),
  )
  let err = try
    @harmony.plan_bassline(
      [Named(try! @harmony.Chord::parse("C"))],
      range=narrow,
    )
  catch {
    @harmony.ProgressionPlanError(step~, kind~) => Some((step, kind))
  } noraise {
    _ => None
  }
  @debug.assert_eq(
    err,
    Some((0, @harmony.PlanErrorKind::NoBassInRange(@harmony.PitchClass(0)))),
  )
}

///|
test "rootless: omits root on 4+ tone chords, protects triads, and allows non-chord-tone slash C/B" {
  let range = try! @harmony.PitchRange(
    @pitch.MidiNote::assume_valid(52),
    @pitch.MidiNote::assume_valid(76),
  )
  let constraints = @harmony.VoicingConstraints(
    range~,
    spacing=Drop2,
    bass=Rootless,
  )
  let steps : Array[@harmony.HarmonicStep] = [
    Named(try! @harmony.Chord::parse("Cm9")),
    Named(try! @harmony.Chord::parse("C")),
    Named(try! @harmony.Chord::parse("C/B")),
  ]
  let (voicings, _) = try! @harmony.plan_progression(
    steps,
    constraints,
    Nearest,
  )
  // Cm9 omits root C (pitch class 0), leaving 4 tones.
  assert_eq(voicings[0].pitches().length(), 4)
  assert_false(voicings[0].pitch_set().contains(@harmony.PitchClass(0)))
  // Triad C keeps all 3 tones (protected for Drop2 and triad fullness).
  assert_eq(voicings[1].pitches().length(), 3)
  assert_true(voicings[1].pitch_set().contains(@harmony.PitchClass(0)))
  // Non-chord-tone slash chord C/B plans upper C triad cleanly without BassNotAChordTone.
  assert_eq(voicings[2].pitches().length(), 3)
  assert_false(voicings[2].pitch_set().contains(@harmony.PitchClass(11)))
}
