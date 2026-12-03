///|
fn voicing(pitches : Array[Int32]) -> @harmony.Voicing raise {
  @harmony.Voicing(pitches)
}

///|
fn all_pitches(voicings : Array[@harmony.Voicing]) -> Array[Array[Int32]] {
  voicings.map(v => v.pitches())
}

///|
let c_major : @harmony.Chord = @harmony.Chord(@harmony.PitchClass(0), Major)

///|
test "C to F keeps C and moves 3 semitones, not 15 for root position" {
  let c4 = c_major.root_position(4)
  let f_major = @harmony.Chord(@harmony.PitchClass(5), Major)
  let parallel = c4.transition_to(f_major.root_position(4))
  @debug.assert_eq(parallel.displacement, 15)
  let led = c4.lead_to(f_major.voicings(low=48, high=84)).unwrap()
  @debug.assert_eq(led.target.pitches(), [60, 65, 69])
  @debug.assert_eq(led.moves, [Keep(60), Move(64, 65), Move(67, 69)])
  @debug.assert_eq(led.displacement, 3)
  @debug.assert_eq(led.cost, 3)
}

///|
test "voicings choose inversions by range and bass" {
  @debug.assert_eq(all_pitches(c_major.voicings(low=60, high=72)), [
    [60, 64, 67],
    [64, 67, 72],
  ])
  @debug.assert_eq(all_pitches(c_major.voicings(low=60, high=72, bass=Root)), [
    [60, 64, 67],
  ])
  @debug.assert_eq(
    all_pitches(
      c_major.voicings(low=48, high=72, bass=Tone(@harmony.PitchClass(7))),
    ),
    [[55, 60, 64]],
  )
  // D is not a tone of C major, so nothing can sit in the bass.
  @debug.assert_eq(
    c_major.voicings(low=0, high=127, bass=Tone(@harmony.PitchClass(2))),
    [],
  )
}

///|
test "drop-2 lowers the second-highest close tone an octave" {
  @debug.assert_eq(
    all_pitches(c_major.voicings(low=48, high=72, spacing=Drop2)),
    [[48, 55, 64], [52, 60, 67], [55, 64, 72]],
  )
  let g7 = @harmony.Chord(@harmony.PitchClass(7), Dominant7)
  // Close G7 from G3 is 55 59 62 65; its 62 drops to 50.
  @debug.assert_eq(
    all_pitches(
      g7.voicings(
        low=48,
        high=67,
        bass=Tone(@harmony.PitchClass(2)),
        spacing=Drop2,
      ),
    ),
    [[50, 55, 59, 65]],
  )
}

///|
test "impossible ranges and spacings leave no voicing" {
  // A triad spans at least a fifth.
  @debug.assert_eq(c_major.voicings(low=60, high=66), [])
  @debug.assert_eq(c_major.voicings(low=72, high=60), [])
  // The range is clamped to MIDI: 120 124 127 fits, nothing above it does.
  @debug.assert_eq(all_pitches(c_major.voicings(low=118, high=500)), [
    [120, 124, 127],
  ])
  @debug.assert_eq(c_major.voicings(low=121, high=500), [])
  @debug.assert_eq(c_major.voicings(low=-50, high=-1), [])
  // Omitting the fifth leaves two tones, too few to drop.
  @debug.assert_eq(
    c_major.voicings(low=0, high=127, spacing=Drop2, max_tones=2),
    [],
  )
}

///|
test "only the perfect fifth is omitted to fit max_tones" {
  let c9 = @harmony.Chord(@harmony.PitchClass(0), Dominant9)
  let four = c9.voicings(low=48, high=72, max_tones=4)
  guard four is [_, ..] else { fail("C9 without its fifth should fit") }
  for v in four {
    let classes = v.pitches().map(pitch => pitch % 12)
    classes.sort()
    @debug.assert_eq(classes, [0, 2, 4, 10])
  }
  // Enough room keeps every tone.
  @debug.assert_eq(
    c_major.voicings(low=60, high=72, max_tones=3),
    c_major.voicings(low=60, high=72),
  )
  // C diminished has no perfect fifth, so it cannot shrink.
  let c_dim = @harmony.Chord(@harmony.PitchClass(0), Diminished)
  @debug.assert_eq(c_dim.voicings(low=0, high=127, max_tones=2), [])
  // An omitted fifth cannot be the bass.
  @debug.assert_eq(
    c9.voicings(low=0, high=127, bass=Tone(@harmony.PitchClass(7)), max_tones=4),
    [],
  )
  @debug.assert_eq(c_major.voicings(low=0, high=127, max_tones=0), [])
}

///|
test "a larger target adds the voice that leaves the least displacement" {
  // Keep G; of the three ways to pair C and E with B, D and F, adding D
  // moves least: C to B and E to F.
  let t = voicing([60, 64, 67]).transition_to(voicing([59, 62, 65, 67]))
  @debug.assert_eq(t.moves, [Move(60, 59), Move(64, 65), Keep(67), Add(62)])
  @debug.assert_eq(t.displacement, 2)
  let grow = voicing([60]).transition_to(voicing([55, 60, 64, 67]))
  @debug.assert_eq(grow.moves, [Keep(60), Add(55), Add(64), Add(67)])
  @debug.assert_eq(grow.displacement, 0)
}

///|
test "a smaller target removes the voice that leaves the least displacement" {
  let t = voicing([59, 62, 65, 67]).transition_to(voicing([60, 64, 67]))
  @debug.assert_eq(t.moves, [Move(59, 60), Remove(62), Move(65, 64), Keep(67)])
  @debug.assert_eq(t.displacement, 2)
}

///|
test "doubled pitch classes lead as separate voices" {
  // Both Cs are voices: the upper one is a common tone, the lower one moves.
  let t = voicing([48, 60, 64, 67]).transition_to(voicing([53, 60, 65, 69]))
  @debug.assert_eq(t.moves, [Move(48, 53), Keep(60), Move(64, 65), Move(67, 69)])
  @debug.assert_eq(t.displacement, 8)
  let same = voicing([48, 60, 64]).transition_to(
    voicing([48, 60, 64]),
    cost=@harmony.LeadingCost(moved_voice=10),
  )
  @debug.assert_eq(same.moves, [Keep(48), Keep(60), Keep(64)])
  @debug.assert_eq(same.cost, 0)
}

///|
test "on equal displacement the higher voice is added or removed" {
  let up = voicing([60]).transition_to(voicing([58, 62]))
  @debug.assert_eq(up.moves, [Move(60, 58), Add(62)])
  let down = voicing([58, 62]).transition_to(voicing([60]))
  @debug.assert_eq(down.moves, [Move(58, 60), Remove(62)])
}

///|
test "lead_to breaks equal costs by displacement, then candidate order" {
  let from = voicing([60])
  let low = voicing([58])
  let high = voicing([62])
  @debug.assert_eq(from.lead_to([low, high]).unwrap().target, low)
  @debug.assert_eq(from.lead_to([high, low]).unwrap().target, high)
  @debug.assert_eq(from.lead_to([]), None)
  // With no semitone weight both cost 1, so the smaller displacement wins.
  let free = @harmony.LeadingCost(semitone=0, moved_voice=1)
  let near = voicing([61])
  @debug.assert_eq(from.lead_to([high, near], cost=free).unwrap().target, near)
}

///|
test "the cost policy decides between fewer semitones and fewer moved voices" {
  let c = voicing([60, 64, 67])
  // Every voice up a semitone, or one voice up four.
  let shifted = voicing([61, 65, 68])
  let one_voice = voicing([60, 64, 71])
  let by_distance = c.lead_to([shifted, one_voice]).unwrap()
  @debug.assert_eq(by_distance.target, shifted)
  @debug.assert_eq(by_distance.cost, 3)
  let common_tones = @harmony.LeadingCost(moved_voice=1)
  let by_common_tones = c
    .lead_to([shifted, one_voice], cost=common_tones)
    .unwrap()
  @debug.assert_eq(by_common_tones.target, one_voice)
  @debug.assert_eq(by_common_tones.cost, 5)
  // Negative weights count as 0.
  @debug.assert_eq(
    c.transition_to(shifted, cost=@harmony.LeadingCost(semitone=-2)).cost,
    0,
  )
}
