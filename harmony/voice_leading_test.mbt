///|
fn voicing(pitches : Array[Int32]) -> @harmony.Voicing raise {
  @harmony.Voicing(pitches.map(n))
}

///|
fn range(low : Int32, high : Int32) -> @harmony.PitchRange raise {
  @harmony.PitchRange(n(low), n(high))
}

///|
fn all_pitches(voicings : Array[@harmony.Voicing]) -> Array[Array[Int32]] {
  voicings.map(v => numbers(v.pitches()))
}

///|
fn request_error(
  request : () -> Array[@harmony.Voicing] raise @harmony.VoicingRequestError,
) -> @harmony.VoicingRequestError? {
  try request() catch {
    error => Some(error)
  } noraise {
    _ => None
  }
}

///|
fn is_range(low : Int32, high : Int32) -> Bool {
  try @harmony.PitchRange(n(low), n(high)) catch {
    @harmony.InvalidPitchRange => false
  } noraise {
    _ => true
  }
}

///|
fn c_major() -> @harmony.Chord raise @harmony.InvalidChord {
  @harmony.Chord(@harmony.PitchClass(0), Major)
}

///|
test "C to F keeps C and moves 3 semitones, not 15 for root position" {
  let c4 = c_major().root_position(octave=4)
  let f_major = @harmony.Chord(@harmony.PitchClass(5), Major)
  let parallel = c4.transition_to(f_major.root_position(octave=4))
  @debug.assert_eq(parallel.displacement, 15)
  let led = c4.lead_to(f_major.voicings(range(48, 84))).unwrap()
  @debug.assert_eq(numbers(led.target.pitches()), [60, 65, 69])
  @debug.assert_eq(led.moves, [
    Keep(n(60)),
    Move(n(64), n(65)),
    Move(n(67), n(69)),
  ])
  @debug.assert_eq(led.displacement, 3)
}

///|
test "prop: a pitch range is exactly two notes that do not run backwards" {
  @qc.quick_check_fn(
    (input : (Int32, Int32)) => {
      let low = (input.0 % 128).abs()
      let high = if input.1 % 2 == 0 { low } else { (input.1 % 128).abs() }
      is_range(low, high) == (low <= high)
    },
    max_success=1000,
  )
}

///|
test "voicings choose inversions by range and bass" {
  @debug.assert_eq(all_pitches(c_major().voicings(range(60, 72))), [
    [60, 64, 67],
    [64, 67, 72],
  ])
  @debug.assert_eq(
    all_pitches(c_major().voicings(range(60, 72), bass=@harmony.PitchClass(0))),
    [[60, 64, 67]],
  )
  @debug.assert_eq(
    all_pitches(c_major().voicings(range(48, 72), bass=@harmony.PitchClass(7))),
    [[55, 60, 64]],
  )
}

///|
test "a bass or omission outside the chord is an error, not an empty result" {
  let d = @harmony.PitchClass(2)
  let g = @harmony.PitchClass(7)
  let midi = range(0, 127)
  @debug.assert_eq(
    request_error(() => (try! c_major()).voicings(midi, bass=d)),
    Some(@harmony.VoicingRequestError::BassNotAChordTone(d)),
  )
  @debug.assert_eq(
    request_error(() => (try! c_major()).voicings(midi, omit=d)),
    Some(@harmony.VoicingRequestError::OmitNotAChordTone(d)),
  )
  @debug.assert_eq(
    request_error(() => (try! c_major()).voicings(midi, bass=g, omit=g)),
    Some(@harmony.VoicingRequestError::BassOmitted(g)),
  )
  @debug.assert_eq(
    request_error(() => {
      (try! c_major()).voicings(midi, bass=g, omit=@harmony.PitchClass(4))
    }),
    None,
  )
}

///|
test "drop-2 lowers the second-highest close tone an octave" {
  @debug.assert_eq(
    all_pitches(c_major().voicings(range(48, 72), spacing=Drop2)),
    [[48, 55, 64], [52, 60, 67], [55, 64, 72]],
  )
  let g7 = @harmony.Chord(@harmony.PitchClass(7), Dominant7)
  // Close G7 from G3 is 55 59 62 65; its 62 drops to 50.
  @debug.assert_eq(
    all_pitches(
      g7.voicings(range(48, 67), bass=@harmony.PitchClass(2), spacing=Drop2),
    ),
    [[50, 55, 59, 65]],
  )
}

///|
test "drop-2 needs three sounding tones" {
  let g = @harmony.PitchClass(7)
  let midi = range(0, 127)
  // C and E alone have no second-highest tone above the bass to drop.
  @debug.assert_eq(
    request_error(() => (try! c_major()).voicings(midi, omit=g, spacing=Drop2)),
    Some(@harmony.VoicingRequestError::TooFewTonesForDrop2),
  )
  // Close spacing still voices them.
  @debug.assert_eq(all_pitches(c_major().voicings(range(60, 67), omit=g)), [
    [60, 64],
  ])
  // A seventh chord without its fifth keeps three tones to drop from.
  let g7 = @harmony.Chord(g, Dominant7)
  @debug.assert_eq(
    request_error(() => {
      g7.voicings(midi, omit=@harmony.PitchClass(2), spacing=Drop2)
    }),
    None,
  )
}

///|
test "a range too narrow for the chord leaves no voicing" {
  // A triad spans at least a fifth.
  @debug.assert_eq(c_major().voicings(range(60, 66)), [])
  @debug.assert_eq(c_major().voicings(range(60, 60)), [])
  // At the top of MIDI only 120 124 127 fits.
  @debug.assert_eq(all_pitches(c_major().voicings(range(118, 127))), [
    [120, 124, 127],
  ])
  @debug.assert_eq(c_major().voicings(range(121, 127)), [])
}

///|
test "an omitted tone is the only chord tone left out" {
  let c9 = @harmony.Chord(@harmony.PitchClass(0), Dominant9)
  let without_fifth = c9.voicings(range(48, 72), omit=@harmony.PitchClass(7))
  guard without_fifth is [_, ..] else { fail("C9 without G should fit") }
  for v in without_fifth {
    let classes = v.pitches().map(pitch => pitch.number() % 12)
    classes.sort()
    @debug.assert_eq(classes, [0, 2, 4, 10])
  }
  // Without an omission every tone sounds.
  for v in c9.voicings(range(36, 84)) {
    let classes = v.pitches().map(pitch => pitch.number() % 12)
    classes.sort()
    @debug.assert_eq(classes, [0, 2, 4, 7, 10])
  }
}

///|
test "a larger target adds the voice that leaves the least displacement" {
  // Keep G; of the three ways to pair C and E with B, D and F, adding D
  // moves least: C to B and E to F.
  let t = voicing([60, 64, 67]).transition_to(voicing([59, 62, 65, 67]))
  @debug.assert_eq(t.moves, [
    Move(n(60), n(59)),
    Move(n(64), n(65)),
    Keep(n(67)),
    Add(n(62)),
  ])
  @debug.assert_eq(t.displacement, 2)
  let grow = voicing([60]).transition_to(voicing([55, 60, 64, 67]))
  @debug.assert_eq(grow.moves, [Keep(n(60)), Add(n(55)), Add(n(64)), Add(n(67))])
  @debug.assert_eq(grow.displacement, 0)
}

///|
test "a smaller target removes the voice that leaves the least displacement" {
  let t = voicing([59, 62, 65, 67]).transition_to(voicing([60, 64, 67]))
  @debug.assert_eq(t.moves, [
    Move(n(59), n(60)),
    Remove(n(62)),
    Move(n(65), n(64)),
    Keep(n(67)),
  ])
  @debug.assert_eq(t.displacement, 2)
}

///|
test "doubled pitch classes lead as separate voices" {
  // Both Cs are voices: the upper one is a common tone, the lower one moves.
  let t = voicing([48, 60, 64, 67]).transition_to(voicing([53, 60, 65, 69]))
  @debug.assert_eq(t.moves, [
    Move(n(48), n(53)),
    Keep(n(60)),
    Move(n(64), n(65)),
    Move(n(67), n(69)),
  ])
  @debug.assert_eq(t.displacement, 8)
  let same = voicing([48, 60, 64]).transition_to(voicing([48, 60, 64]))
  @debug.assert_eq(same.moves, [Keep(n(48)), Keep(n(60)), Keep(n(64))])
  @debug.assert_eq(same.displacement, 0)
}

///|
test "on equal displacement the higher voice is added or removed" {
  let up = voicing([60]).transition_to(voicing([58, 62]))
  @debug.assert_eq(up.moves, [Move(n(60), n(58)), Add(n(62))])
  let down = voicing([58, 62]).transition_to(voicing([60]))
  @debug.assert_eq(down.moves, [Move(n(58), n(60)), Remove(n(62))])
}

///|
fn count(
  transition : @harmony.Transition,
  kind : (@harmony.VoiceMove) -> Bool,
) -> Int32 {
  transition.moves.filter(kind).length()
}

///|
test "lead_to breaks equal costs by displacement, then candidate order" {
  let from = voicing([60])
  let low = voicing([58])
  let high = voicing([62])
  @debug.assert_eq(from.lead_to([low, high]).unwrap().target, low)
  @debug.assert_eq(from.lead_to([high, low]).unwrap().target, high)
  @debug.assert_eq(from.lead_to([]), None)
  // Counting moved voices, both cost 1, so the smaller displacement wins.
  let moved_voices = (t : @harmony.Transition) => {
    count(t, step => step is Move(_, _))
  }
  let near = voicing([61])
  @debug.assert_eq(
    from.lead_to([high, near], cost=moved_voices).unwrap().target,
    near,
  )
}

///|
test "the cost policy decides between fewer semitones and fewer moved voices" {
  let c = voicing([60, 64, 67])
  // Every voice up a semitone, or one voice up four.
  let shifted = voicing([61, 65, 68])
  let one_voice = voicing([60, 64, 71])
  @debug.assert_eq(c.lead_to([shifted, one_voice]).unwrap().target, shifted)
  let common_tones = (t : @harmony.Transition) => {
    t.displacement + count(t, step => step is Move(_, _))
  }
  @debug.assert_eq(
    c.lead_to([shifted, one_voice], cost=common_tones).unwrap().target,
    one_voice,
  )
}

///|
test "the cost policy can price added and removed voices" {
  let c = voicing([60, 64, 67])
  // B D G as three voices moves 3 semitones; adding F moves only 2.
  let three = voicing([59, 62, 67])
  let four = voicing([59, 62, 65, 67])
  @debug.assert_eq(c.lead_to([three, four]).unwrap().target, four)
  let priced_add = (t : @harmony.Transition) => {
    t.displacement + 2 * count(t, step => step is Add(_))
  }
  @debug.assert_eq(
    c.lead_to([three, four], cost=priced_add).unwrap().target,
    three,
  )
  // Dropping to the common tone alone moves nothing unless removals cost.
  let g = voicing([67])
  @debug.assert_eq(c.lead_to([three, g]).unwrap().target, g)
  let priced_remove = (t : @harmony.Transition) => {
    t.displacement + 2 * count(t, step => step is Remove(_))
  }
  @debug.assert_eq(
    c.lead_to([three, g], cost=priced_remove).unwrap().target,
    three,
  )
}
