///|
test "pitch classes are enharmonic semitones that wrap at the octave" {
  let c = @harmony.PitchClass(0)
  @debug.assert_eq(c.semitone(), 0)
  @debug.assert_eq(@harmony.PitchClass(12), c)
  @debug.assert_eq(@harmony.PitchClass(-1).semitone(), 11)
  @debug.assert_eq(@harmony.PitchClass(-13).semitone(), 11)
  @debug.assert_eq(@harmony.PitchClass(25).semitone(), 1)
  @debug.assert_eq(c.transpose(-3).semitone(), 9)
  @debug.assert_eq(@harmony.PitchClass(10).transpose(14).semitone(), 0)
}

///|
let quality_cases : Array[(@harmony.ChordQuality, Array[Int32])] = [
  (Major, [0, 4, 7]),
  (Minor, [0, 3, 7]),
  (Diminished, [0, 3, 6]),
  (Augmented, [0, 4, 8]),
  (Sus2, [0, 2, 7]),
  (Sus4, [0, 5, 7]),
  (Major6, [0, 4, 7, 9]),
  (Minor6, [0, 3, 7, 9]),
  (Dominant7, [0, 4, 7, 10]),
  (Major7, [0, 4, 7, 11]),
  (Minor7, [0, 3, 7, 10]),
  (MinorMajor7, [0, 3, 7, 11]),
  (HalfDiminished7, [0, 3, 6, 10]),
  (Diminished7, [0, 3, 6, 9]),
  (Augmented7, [0, 4, 8, 10]),
  (Dominant7Sus4, [0, 5, 7, 10]),
  (Add9, [0, 4, 7, 14]),
  (Dominant9, [0, 4, 7, 10, 14]),
  (Major9, [0, 4, 7, 11, 14]),
  (Minor9, [0, 3, 7, 10, 14]),
]

///|
test "chord qualities stack semitones above the root" {
  for case in quality_cases {
    @debug.assert_eq(case.0.intervals(), case.1)
  }
}

///|
fn semitones(pitch_classes : Array[@harmony.PitchClass]) -> Array[Int32] {
  pitch_classes.map(pc => pc.semitone())
}

///|
test "a chord is a root pitch class and a quality, built without strings" {
  let b_major = @harmony.Chord(@harmony.PitchClass(11), Major)
  @debug.assert_eq(semitones(b_major.pitch_classes()), [11, 3, 6])
  // Extensions above the octave fold back into pitch classes: D is the ninth.
  let c9 = @harmony.Chord(@harmony.PitchClass(0), Dominant9)
  @debug.assert_eq(semitones(c9.pitch_classes()), [0, 4, 7, 10, 2])
}

///|
test "transposing a chord moves its root and keeps its quality" {
  let a_minor7 = @harmony.Chord(@harmony.PitchClass(9), Minor7)
  let up = a_minor7.transpose(5)
  @debug.assert_eq(up, @harmony.Chord(@harmony.PitchClass(2), Minor7))
  @debug.assert_eq(a_minor7.transpose(-21), up.transpose(-26))
}

///|
fn chord(root : Int32, quality : @harmony.ChordQuality) -> @harmony.Chord {
  @harmony.Chord(@harmony.PitchClass(root), quality)
}

///|
fn degrees(
  key : @harmony.Key,
  build : (@harmony.Key, Int32) -> @harmony.Chord?,
) -> Array[@harmony.Chord?] {
  [1, 2, 3, 4, 5, 6, 7].map(degree => build(key, degree))
}

///|
test "C major builds I to vii° and their sevenths" {
  let c_major = @harmony.Key(@harmony.PitchClass(0), Major)
  @debug.assert_eq(degrees(c_major, @harmony.Key::triad), [
    Some(chord(0, Major)),
    Some(chord(2, Minor)),
    Some(chord(4, Minor)),
    Some(chord(5, Major)),
    Some(chord(7, Major)),
    Some(chord(9, Minor)),
    Some(chord(11, Diminished)),
  ])
  @debug.assert_eq(degrees(c_major, @harmony.Key::seventh), [
    Some(chord(0, Major7)),
    Some(chord(2, Minor7)),
    Some(chord(4, Minor7)),
    Some(chord(5, Major7)),
    Some(chord(7, Dominant7)),
    Some(chord(9, Minor7)),
    Some(chord(11, HalfDiminished7)),
  ])
}

///|
test "keys with accidentals wrap their degrees around the octave" {
  // E-flat major: Fm, Gm, Ab, Bb7, Cm and D° cross B to C.
  let e_flat = @harmony.Key(@harmony.PitchClass(3), Major)
  @debug.assert_eq(degrees(e_flat, @harmony.Key::triad), [
    Some(chord(3, Major)),
    Some(chord(5, Minor)),
    Some(chord(7, Minor)),
    Some(chord(8, Major)),
    Some(chord(10, Major)),
    Some(chord(0, Minor)),
    Some(chord(2, Diminished)),
  ])
  // F-sharp major's leading tone is E#, the pitch class of F.
  let f_sharp = @harmony.Key(@harmony.PitchClass(6), Major)
  @debug.assert_eq(f_sharp.seventh(7), Some(chord(5, HalfDiminished7)))
  @debug.assert_eq(f_sharp.seventh(5), Some(chord(1, Dominant7)))
}

///|
test "natural minor keys use the minor scale" {
  // E minor's relative major is G, so its degrees wrap past B to C and D.
  let e_minor = @harmony.Key(@harmony.PitchClass(4), Minor)
  @debug.assert_eq(degrees(e_minor, @harmony.Key::triad), [
    Some(chord(4, Minor)),
    Some(chord(6, Diminished)),
    Some(chord(7, Major)),
    Some(chord(9, Minor)),
    Some(chord(11, Minor)),
    Some(chord(0, Major)),
    Some(chord(2, Major)),
  ])
  @debug.assert_eq(degrees(e_minor, @harmony.Key::seventh), [
    Some(chord(4, Minor7)),
    Some(chord(6, HalfDiminished7)),
    Some(chord(7, Major7)),
    Some(chord(9, Minor7)),
    Some(chord(11, Minor7)),
    Some(chord(0, Major7)),
    Some(chord(2, Dominant7)),
  ])
}

///|
test "scale degrees run from 1 to 7" {
  let c_major = @harmony.Key(@harmony.PitchClass(0), Major)
  @debug.assert_eq(c_major.triad(0), None)
  @debug.assert_eq(c_major.triad(8), None)
  @debug.assert_eq(c_major.seventh(-1), None)
}

///|
fn pitches(
  voice : () -> @harmony.Voicing raise @harmony.InvalidVoicing,
) -> Array[Int32]? {
  try voice() catch {
    @harmony.InvalidVoicing => None
  } noraise {
    voicing => Some(numbers(voicing.pitches()))
  }
}

///|
fn n(number : Int32) -> @pitch.MidiNote {
  @pitch.MidiNote::assume_valid(number)
}

///|
fn numbers(notes : Array[@pitch.MidiNote]) -> Array[Int32] {
  notes.map(note => note.number())
}

///|
/// `root` plus each of `intervals`, or `None` when one is above 127.
fn stacked(root : Int32, intervals : Array[Int32]) -> Array[Int32]? {
  let stack = intervals.map(interval => root + interval)
  if root >= 0 && stack.all(pitch => pitch <= 127) {
    Some(stack)
  } else {
    None
  }
}

///|
test "prop: a quality voices its intervals upward from a root note" {
  @qc.quick_check_fn(
    (input : (Int32, Int32)) => {
      let (quality, intervals) = quality_cases[(input.0 % 20).abs()]
      let root = (input.1 % 128).abs()
      pitches(() => quality.voice(n(root))) == stacked(root, intervals)
    },
    max_success=1000,
  )
}

///|
test "prop: root position voices from the root in its octave, C4 at 60" {
  @qc.quick_check_fn(
    (input : (Int32, Int32, Int32)) => {
      let (quality, intervals) = quality_cases[(input.0 % 20).abs()]
      let root = (input.1 % 12).abs()
      let octave = (input.2 % 14).abs() - 3
      pitches(() => chord(root, quality).root_position(octave)) ==
      stacked(12 * (octave + 1) + root, intervals)
    },
    max_success=1000,
  )
}

///|
test "prop: a voicing is exactly some strictly ascending notes, which it owns" {
  @qc.quick_check_fn(
    (input : (Bool, Array[Int32])) => {
      let (ascending, raw) = input
      let ints = raw.map(number => (number % 128).abs())
      if ascending {
        ints.sort()
      }
      let strictly = ints.length() > 0 &&
        (1).until(ints.length()).all(i => ints[i - 1] < ints[i])
      let notes = ints.map(n)
      match pitches(() => @harmony.Voicing(notes)) {
        None => !strictly
        Some(got) => {
          let voicing = @harmony.Voicing(notes) catch { _ => return false }
          if notes.length() > 0 {
            notes[0] = n(127 - ints[0])
            voicing.pitches()[0] = n(127 - ints[0])
          }
          strictly && got == ints && numbers(voicing.pitches()) == got
        }
      }
    },
    max_success=1000,
  )
}

///|
test "extended qualities and compositional modifiers produce expected pitch classes" {
  let c = @harmony.PitchClass(0)
  let g = @harmony.PitchClass(7)
  let ab = @harmony.PitchClass(8)

  // Cm9: C Eb G Bb D
  let cm9 = @harmony.Chord::new(c, Minor9)
  @debug.assert_eq(semitones(cm9.pitch_classes()), [0, 3, 7, 10, 2])

  // Abmaj7#11: Ab C Eb G D
  let ab_maj7_s11 = @harmony.Chord::new(ab, Major7, modifiers=[Alter(Sharp11)])
  @debug.assert_eq(ab_maj7_s11.intervals(), [0, 4, 7, 11, 18])
  @debug.assert_eq(semitones(ab_maj7_s11.pitch_classes()), [8, 0, 3, 7, 2])

  // G7b9#5: G B D# F Ab
  let g7_b9_s5 = @harmony.Chord::new(g, Dominant7, modifiers=[
    Alter(Flat9),
    Alter(Sharp5),
  ])
  @debug.assert_eq(g7_b9_s5.intervals(), [0, 4, 8, 10, 13])
  @debug.assert_eq(semitones(g7_b9_s5.pitch_classes()), [7, 11, 3, 5, 8])

  // Modifier order normalizes canonically: G7b9#5 == G7#5b9
  let g7_s5_b9 = @harmony.Chord::new(g, Dominant7, modifiers=[
    Alter(Sharp5),
    Alter(Flat9),
  ])
  @debug.assert_eq(g7_b9_s5, g7_s5_b9)

  // CmMaj9: C Eb G B D
  let cm_maj9 = @harmony.Chord::new(c, MinorMajor9)
  @debug.assert_eq(cm_maj9.intervals(), [0, 3, 7, 11, 14])
  @debug.assert_eq(semitones(cm_maj9.pitch_classes()), [0, 3, 7, 11, 2])

  // Cm6add9: C Eb G A D
  let cm6_add9 = @harmony.Chord::new(c, Minor6, modifiers=[Add(Add9)])
  @debug.assert_eq(cm6_add9.intervals(), [0, 3, 7, 9, 14])
  @debug.assert_eq(semitones(cm6_add9.pitch_classes()), [0, 3, 7, 9, 2])

  // Cmaj7no5: C E B
  let cmaj7_no5 = @harmony.Chord::new(c, Major7, modifiers=[Omit(No5)])
  @debug.assert_eq(cmaj7_no5.intervals(), [0, 4, 11])
  @debug.assert_eq(semitones(cmaj7_no5.pitch_classes()), [0, 4, 11])

  // G7#9b13: G B D F A# Eb
  let g7_s9_b13 = @harmony.Chord::new(g, Dominant7, modifiers=[
    Alter(Sharp9),
    Alter(Flat13),
  ])
  @debug.assert_eq(g7_s9_b13.intervals(), [0, 4, 7, 10, 15, 20])
  @debug.assert_eq(semitones(g7_s9_b13.pitch_classes()), [7, 11, 2, 5, 10, 3])

  // C13b9 replaces the implicit natural 9th with b9
  let c13_b9 = @harmony.Chord::new(c, Dominant13, modifiers=[Alter(Flat9)])
  @debug.assert_eq(c13_b9.intervals(), [0, 4, 7, 10, 13, 21])

  // Cadd9add11: C E G D F
  let c_add9_add11 = @harmony.Chord::new(c, Major, modifiers=[
    Add(Add9),
    Add(Add11),
  ])
  @debug.assert_eq(c_add9_add11.intervals(), [0, 4, 7, 14, 17])

  // Extended 11th and 13th qualities
  @debug.assert_eq(@harmony.ChordQuality::Minor11.intervals(), [
    0, 3, 7, 10, 14, 17,
  ])
  @debug.assert_eq(@harmony.ChordQuality::Dominant13.intervals(), [
    0, 4, 7, 10, 14, 21,
  ])
  @debug.assert_eq(@harmony.ChordQuality::Major13.intervals(), [
    0, 4, 7, 11, 14, 21,
  ])
}

///|
test "contradictory or duplicate chord modifiers are rejected" {
  let c = @harmony.PitchClass(0)
  fn try_build(
    quality : @harmony.ChordQuality,
    modifiers : Array[@harmony.ChordModifier],
  ) -> Result[@harmony.Chord, @harmony.InvalidChord] {
    try @harmony.Chord::new(c, quality, modifiers~) catch {
      err => Err(err)
    } noraise {
      ch => Ok(ch)
    }
  }

  // Duplicate modifier
  assert_true(
    try_build(Dominant7, [Alter(Flat9), Alter(Flat9)])
    is Err(DuplicateModifier(_)),
  )
  // Conflicting 5th alterations or omission
  assert_true(
    try_build(Dominant7, [Alter(Flat5), Alter(Sharp5)])
    is Err(ConflictingModifier(_)),
  )
  assert_true(
    try_build(Dominant7, [Alter(Sharp5), Omit(No5)])
    is Err(ConflictingModifier(_)),
  )
  assert_true(
    try_build(Dominant7, [Omit(No5), Alter(Sharp5)])
    is Err(ConflictingModifier(_)),
  )
  assert_true(
    try_build(Diminished, [Alter(Sharp5)]) is Err(ConflictingModifier(_)),
  )
  assert_true(try_build(Augmented, [Omit(No5)]) is Err(ConflictingModifier(_)))
  // Explicit 9th / 11th / 13th conflicts
  assert_true(
    try_build(Dominant9, [Alter(Flat9)]) is Err(ConflictingModifier(_)),
  )
  assert_true(try_build(Dominant9, [Add(Add9)]) is Err(ConflictingModifier(_)))
  assert_true(
    try_build(Minor11, [Alter(Sharp11)]) is Err(ConflictingModifier(_)),
  )
  assert_true(
    try_build(Dominant13, [Alter(Flat13)]) is Err(ConflictingModifier(_)),
  )
  // Missing omitted tone
  assert_true(try_build(Sus4, [Omit(No3)]) is Err(MissingOmittedTone(No3)))
  // Pitch-class collision (b3 = 3 vs #9 = 15, #5 = 8 vs b13 = 20, b5 = 6 vs #11 = 18)
  assert_true(try_build(Minor7, [Alter(Sharp9)]) is Err(DuplicatePitchClass(3)))
  assert_true(
    try_build(Dominant7, [Alter(Sharp5), Alter(Flat13)])
    is Err(DuplicatePitchClass(8)),
  )
  assert_true(
    try_build(HalfDiminished7, [Alter(Sharp11)]) is Err(DuplicatePitchClass(6)),
  )
}

///|
test "slash chords place bass below root, preserve harmonic root, and transpose both" {
  let c = @harmony.PitchClass(0)
  let db = @harmony.PitchClass(1)
  let f = @harmony.PitchClass(5)
  let g = @harmony.PitchClass(7)

  // Chord-tone bass: Fmaj7/C -> bass C4(60) below F4(65)
  let fmaj7_c = @harmony.Chord::new(f, Major7, bass=c)
  @debug.assert_eq(fmaj7_c.root, f)
  @debug.assert_eq(fmaj7_c.bass, Some(c))
  @debug.assert_eq(
    pitches(() => fmaj7_c.root_position(4)),
    Some([60, 65, 69, 72, 76]),
  )

  // Dbmaj7/C -> bass C4(60) below Db4(61)
  let dbmaj7_c = @harmony.Chord::new(db, Major7, bass=c)
  @debug.assert_eq(dbmaj7_c.root, db)
  @debug.assert_eq(
    pitches(() => dbmaj7_c.root_position(4)),
    Some([60, 61, 65, 68, 72]),
  )

  // Non-chord-tone bass: G/C -> harmonic root stays G, bass C4(60) below G4(67)
  let g_over_c = @harmony.Chord::new(g, Major, bass=c)
  @debug.assert_eq(g_over_c.root, g)
  @debug.assert_eq(g_over_c.bass, Some(c))
  @debug.assert_eq(semitones(g_over_c.pitch_classes()), [7, 11, 2, 0])
  @debug.assert_eq(
    pitches(() => g_over_c.root_position(4)),
    Some([60, 67, 71, 74]),
  )

  // Transposition moves both root and bass
  let a_over_d = g_over_c.transpose(2)
  @debug.assert_eq(a_over_d.root, @harmony.PitchClass(9))
  @debug.assert_eq(a_over_d.bass, Some(@harmony.PitchClass(2)))

  // Voicings respects chord's own slash bass by default, even for non-chord-tone bass
  let range = @harmony.PitchRange(n(48), n(72))
  let voicings = g_over_c.voicings(range)
  assert_true(voicings.length() > 0)
  for v in voicings {
    @debug.assert_eq(@harmony.PitchClass(v.pitches()[0].number()), c)
  }
}

///|
test "Chord normalizes compound quality aliases to canonical form" {
  let c = @harmony.PitchClass(0)
  let g = @harmony.PitchClass(7)
  // Add9 == Major + add9
  let c_add9_alias = @harmony.Chord(c, Add9)
  let c_add9_comp = @harmony.Chord::new(c, Major, modifiers=[Add(Add9)])
  @debug.assert_eq(c_add9_alias, c_add9_comp)
  @debug.assert_eq(c_add9_alias.quality, Major)
  @debug.assert_eq(c_add9_alias.modifiers(), [Add(Add9)])
  // HalfDiminished7 == Minor7 + b5
  let c_hdim_alias = @harmony.Chord(c, HalfDiminished7)
  let c_hdim_comp = @harmony.Chord::new(c, Minor7, modifiers=[Alter(Flat5)])
  @debug.assert_eq(c_hdim_alias, c_hdim_comp)
  @debug.assert_eq(c_hdim_alias.quality, Minor7)
  @debug.assert_eq(c_hdim_alias.modifiers(), [Alter(Flat5)])
  // Augmented7 == Dominant7 + #5 (and with additional modifiers)
  let g_aug7_b9 = @harmony.Chord::new(g, Augmented7, modifiers=[Alter(Flat9)])
  let g_7_b9_s5 = @harmony.Chord::new(g, Dominant7, modifiers=[
    Alter(Flat9),
    Alter(Sharp5),
  ])
  @debug.assert_eq(g_aug7_b9, g_7_b9_s5)
  @debug.assert_eq(g_aug7_b9.quality, Dominant7)
}
