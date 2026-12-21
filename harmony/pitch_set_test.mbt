///|
test "PitchSet membership, union, intersection, and transposition" {
  let c = @harmony.PitchClass(0)
  let d = @harmony.PitchClass(2)
  let e = @harmony.PitchClass(4)
  let f = @harmony.PitchClass(5)
  let g = @harmony.PitchClass(7)
  let a = @harmony.PitchClass(9)

  let dm9_upper = @harmony.PitchSet::from([f, a, c, e])
  let quartal = @harmony.PitchSet::from([g, c, d, e])
  let empty : @harmony.PitchSet = Default::default()

  @debug.assert_eq(empty.is_empty(), true)
  @debug.assert_eq(empty.count(), 0)
  @debug.assert_eq(dm9_upper.count(), 4)
  @debug.assert_eq(dm9_upper.to_array(), [c, e, f, a])
  @debug.assert_eq(dm9_upper.iter().collect(), [c, e, f, a])
  @debug.assert_eq(dm9_upper.remove(f).contains(f), false)

  let common = dm9_upper & quartal
  @debug.assert_eq(common.count(), 2)
  @debug.assert_eq(common, @harmony.PitchSet::from([c, e]))
  @debug.assert_eq((dm9_upper | quartal).count(), 6)

  @debug.assert_eq(
    dm9_upper.transpose(@pitch.Interval(7)).transpose(@pitch.Interval(-7)),
    dm9_upper,
  )
}

///|
test "Chord::pitch_set and Voicing::pitch_set agree across voicings and transposition" {
  let c_maj7 = @harmony.Chord(@harmony.PitchClass(0), Major7)
  let voicing = c_maj7.root_position(octave=4)
  @debug.assert_eq(c_maj7.pitch_set(), voicing.pitch_set())
  @debug.assert_eq(
    c_maj7.pitch_set(),
    @harmony.PitchSet::from([
      @harmony.PitchClass(0),
      @harmony.PitchClass(4),
      @harmony.PitchClass(7),
      @harmony.PitchClass(11),
    ]),
  )

  // Transposing a chord rotates its cached PitchSet consistently.
  let d_maj7 = c_maj7.transpose(@pitch.Interval(2))
  @debug.assert_eq(
    d_maj7.pitch_set(),
    d_maj7.root_position(octave=4).pitch_set(),
  )

  // Slash chord includes non-chord-tone bass in its pitch set.
  let g_over_c = @harmony.Chord(
    @harmony.PitchClass(7),
    Major,
    bass=@harmony.PitchClass(0),
  )
  @debug.assert_eq(
    g_over_c.pitch_set(),
    g_over_c.root_position(octave=4).pitch_set(),
  )
  assert_true(g_over_c.pitch_set().contains(@harmony.PitchClass(0)))
}
