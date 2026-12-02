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
test "chord qualities stack semitones above the root" {
  let cases : Array[(@harmony.ChordQuality, Array[Int32])] = [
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
  for case in cases {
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
  let a_minor = @harmony.Key(@harmony.PitchClass(9), Minor)
  @debug.assert_eq(degrees(a_minor, @harmony.Key::triad), [
    Some(chord(9, Minor)),
    Some(chord(11, Diminished)),
    Some(chord(0, Major)),
    Some(chord(2, Minor)),
    Some(chord(4, Minor)),
    Some(chord(5, Major)),
    Some(chord(7, Major)),
  ])
  @debug.assert_eq(degrees(a_minor, @harmony.Key::seventh), [
    Some(chord(9, Minor7)),
    Some(chord(11, HalfDiminished7)),
    Some(chord(0, Major7)),
    Some(chord(2, Minor7)),
    Some(chord(4, Minor7)),
    Some(chord(5, Major7)),
    Some(chord(7, Dominant7)),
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
    voicing => Some(voicing.pitches())
  }
}

///|
test "root position voices a chord above its root in a MIDI octave" {
  // Octave -1 starts at MIDI 0, so C4 is middle C, MIDI 60.
  @debug.assert_eq(
    pitches(() => chord(0, Major).root_position(4)),
    Some([60, 64, 67]),
  )
  @debug.assert_eq(
    pitches(() => chord(11, Diminished).root_position(3)),
    Some([59, 62, 65]),
  )
  @debug.assert_eq(
    pitches(() => chord(0, Major).root_position(-1)),
    Some([0, 4, 7]),
  )
  @debug.assert_eq(pitches(() => chord(0, Major).root_position(-2)), None)
  // F8's ninth is MIDI 127, the top of the range; F#8's would be 128.
  @debug.assert_eq(
    pitches(() => chord(5, Dominant9).root_position(8)),
    Some([113, 117, 120, 123, 127]),
  )
  @debug.assert_eq(pitches(() => chord(6, Dominant9).root_position(8)), None)
}

///|
test "explicit voicings are strictly ascending MIDI pitches 0 to 127" {
  @debug.assert_eq(
    pitches(() => @harmony.Voicing([0, 60, 127])),
    Some([0, 60, 127]),
  )
  for invalid in [[], [-1, 60], [60, 128], [60, 60], [63, 60]] {
    @debug.assert_eq(pitches(() => @harmony.Voicing(invalid)), None)
  }
}

///|
test "a voicing owns its pitches" {
  let source = [48, 64, 67, 72]
  let voicing = @harmony.Voicing(source)
  source[0] = 0
  voicing.pitches()[1] = 0
  @debug.assert_eq(voicing.pitches(), [48, 64, 67, 72])
}

///|
test "a quality voices upward from any root MIDI pitch" {
  @debug.assert_eq(
    pitches(() => @harmony.ChordQuality::Minor7.voice(59)),
    Some([59, 62, 66, 69]),
  )
  @debug.assert_eq(
    pitches(() => @harmony.ChordQuality::Major.voice(0)),
    Some([0, 4, 7]),
  )
  @debug.assert_eq(pitches(() => @harmony.ChordQuality::Major.voice(-1)), None)
  @debug.assert_eq(
    pitches(() => @harmony.ChordQuality::Major9.voice(113)),
    Some([113, 117, 120, 124, 127]),
  )
  @debug.assert_eq(
    pitches(() => @harmony.ChordQuality::Major9.voice(114)),
    None,
  )
}
