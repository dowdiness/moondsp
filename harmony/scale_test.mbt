///|
let all_scales : ReadOnlyArray[@harmony.Scale] = [
  Major,
  NaturalMinor,
  MajorPentatonic,
  MinorPentatonic,
  Dorian,
  Mixolydian,
  Lydian,
]

///|
fn note(number : Int32) -> @pitch.MidiNote {
  @pitch.MidiNote::assume_valid(number)
}

///|
fn scale_notes(
  scale : @harmony.Scale,
  root : Int32,
  wanted : Array[Int32],
) -> Array[Int32] {
  wanted.map(degree => scale.degree_to_midi(note(root), degree).number)
}

///|
/// The tones of `scale` on `root` by their definition: every MIDI note a whole
/// number of octaves from one of the scale's intervals.
fn tones(scale : @harmony.Scale, root : @harmony.PitchClass) -> Array[Int32] {
  [
    for number in Int32::until(0, 128) if scale
    .intervals()
    .iter()
    .any(interval => root.transpose(interval) == @harmony.PitchClass(number)) =>
      number
  ]
}

///|
test "a scale's degrees count from 1, its root" {
  @debug.assert_eq(scale_notes(Major, 60, [1, 2, 3, 4, 5, 6, 7]), [
    60, 62, 64, 65, 67, 69, 71,
  ])
  @debug.assert_eq(scale_notes(NaturalMinor, 57, [1, 2, 3, 4, 5, 6, 7]), [
    57, 59, 60, 62, 64, 65, 67,
  ])
  @debug.assert_eq(scale_notes(MajorPentatonic, 60, [1, 2, 3, 4, 5]), [
    60, 62, 64, 67, 69,
  ])
  @debug.assert_eq(scale_notes(MinorPentatonic, 57, [1, 2, 3, 4, 5]), [
    57, 60, 62, 64, 67,
  ])
  // D dorian, G mixolydian and F lydian are the white keys.
  @debug.assert_eq(scale_notes(Dorian, 62, [1, 2, 3, 4, 5, 6, 7]), [
    62, 64, 65, 67, 69, 71, 72,
  ])
  @debug.assert_eq(scale_notes(Mixolydian, 67, [1, 2, 3, 4, 5, 6, 7]), [
    67, 69, 71, 72, 74, 76, 77,
  ])
  @debug.assert_eq(scale_notes(Lydian, 65, [1, 2, 3, 4, 5, 6, 7]), [
    65, 67, 69, 71, 72, 74, 76,
  ])
}

///|
test "degrees go on into the octaves above and below" {
  @debug.assert_eq(scale_notes(Major, 60, [8, 10, 15, 0, -1, -6, -13]), [
    72, 76, 84, 59, 57, 48, 36,
  ])
  @debug.assert_eq(scale_notes(MinorPentatonic, 57, [6, 8, 11, 0, -4]), [
    69, 74, 81, 55, 45,
  ])
}

///|
test "a degree outside MIDI is the scale's last tone inside it" {
  // G9 is 127, the highest MIDI note, and is in C major.
  @debug.assert_eq(scale_notes(Major, 120, [5, 6, 100]), [127, 127, 127])
  // In C sharp major 128 follows 126.
  @debug.assert_eq(scale_notes(Major, 121, [4, 5]), [126, 126])
  // In C sharp major pentatonic 10 - 12 comes before 1.
  @debug.assert_eq(scale_notes(MajorPentatonic, 1, [1, 0, -100]), [1, 1, 1])
  @debug.assert_eq(scale_notes(Major, 60, [2147483647, -2147483648]), [127, 0])
}

///|
test "quantize: the nearest tone, and the lower of two" {
  let c = @harmony.PitchClass(0)
  let on_c = (scale : @harmony.Scale, number : Int32) => {
    scale.quantize(c, note(number)).number
  }
  // Each black key lies between two tones of C major.
  @debug.assert_eq([60, 61, 62, 63, 66, 68, 70, 71].map(n => on_c(Major, n)), [
    60, 60, 62, 62, 65, 67, 69, 71,
  ])
  // E to G is three semitones, so F and F sharp have one nearest tone each.
  @debug.assert_eq([64, 65, 66, 67].map(n => on_c(MajorPentatonic, n)), [
    64, 64, 67, 67,
  ])
}

///|
test "quantize stays inside MIDI" {
  let scale : @harmony.Scale = MajorPentatonic
  let c_sharp = @harmony.PitchClass(1)
  // 128 is a tone and would be nearer than 125.
  assert_eq(scale.quantize(c_sharp, note(127)).number, 125)
  assert_eq(scale.quantize(c_sharp, note(0)).number, 1)
}

///|
test "every scale, root and note: quantize is the nearest tone there is" {
  for scale in all_scales {
    for semitone in Int32::until(0, 12) {
      let root = @harmony.PitchClass(semitone)
      let tones = tones(scale, root)
      for number in Int32::until(0, 128) {
        // `tones` ascends, so the first of two equally near is the lower.
        let mut nearest = tones[0]
        for tone in tones {
          if (tone - number).abs() < (nearest - number).abs() {
            nearest = tone
          }
        }
        assert_eq(scale.quantize(root, note(number)).number, nearest)
      }
    }
  }
}

///|
test "every scale and root: the degrees are the tones in order" {
  for scale in all_scales {
    for root in Int32::until(0, 128) {
      let tones = tones(scale, @harmony.PitchClass(root))
      let first = tones.search(root).unwrap()
      // Far outside, at every distance, the last tone on that side.
      for far in [100, 1000, 2147483647] {
        assert_eq(
          scale.degree_to_midi(note(root), far).number,
          tones[tones.length() - 1],
        )
        assert_eq(scale.degree_to_midi(note(root), -far).number, tones[0])
      }
      for i, tone in tones {
        assert_eq(scale.degree_to_midi(note(root), i - first + 1).number, tone)
      }
    }
  }
}

///|
test "the degrees of a key are the roots of its triads" {
  let modes : Array[(@harmony.Mode, @harmony.Scale)] = [
    (Major, Major),
    (Minor, NaturalMinor),
  ]
  for pair in modes {
    let (mode, scale) = pair
    for tonic in Int32::until(60, 72) {
      let key = @harmony.Key(@harmony.PitchClass(tonic), mode)
      for degree in Int32::until(1, 8) {
        @debug.assert_eq(
          @harmony.PitchClass::of_note(
            scale.degree_to_midi(note(tonic), degree),
          ),
          key.triad(degree).unwrap().root,
        )
      }
    }
  }
}
