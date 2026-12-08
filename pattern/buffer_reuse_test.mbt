///|
test "Rational::compare_fraction matches Rational::compare across signs and unreduced fractions" {
  let cases : Array[(@pattern.Rational, Int64, Int64)] = [
    (@pattern.Rational(0L, 1L), 0L, 1L),
    (@pattern.Rational(0L, 1L), 0L, 48000L),
    (@pattern.Rational(1L, 2L), 2L, 4L),
    (@pattern.Rational(1L, 2L), 3L, 6L),
    (@pattern.Rational(1L, 2L), 5L, 11L),
    (@pattern.Rational(1L, 2L), 6L, 11L),
    (@pattern.Rational(-3L, 4L), -6L, 8L),
    (@pattern.Rational(-3L, 4L), -5L, 8L),
    (@pattern.Rational(-3L, 4L), -7L, 8L),
    (@pattern.Rational(123456789L, 48000L), 123456789L, 48000L),
    (@pattern.Rational(123456789L, 48000L), 123456790L, 48000L),
    (@pattern.Rational(123456789L, 48000L), 123456788L, 48000L),
  ]
  for item in cases {
    let (r, num, den) = item
    assert_eq(
      r.compare_fraction(num, den),
      r.compare(@pattern.Rational(num, den)),
    )
  }
}

///|
test "PlaybackPattern::query_for_entry_into matches query_for_entry and filters onsets_only" {
  let epoch = @identity.SourceEpoch::SourceEpoch(1L)
  let a = @pattern.PatternDoc::control_atom(
    id=@identity.PatternNodeId::from_string("a"),
    source_atom=@identity.SourceAtomId::SourceAtomId(epoch, 1L),
    key=@control.Control::Gain,
    value=0.8,
  )
  let b = @pattern.PatternDoc::control_atom(
    id=@identity.PatternNodeId::from_string("b"),
    source_atom=@identity.SourceAtomId::SourceAtomId(epoch, 2L),
    key=@control.Control::Gain,
    value=0.4,
  )
  let seq = @pattern.PatternDoc::sequence(
    id=@identity.PatternNodeId::from_string("seq"),
    docs=[a, b],
  )
  let tracked = seq.lower_tracked()
  let untracked = tracked.as_snapshot()
  let at = @pattern.Placement()
  // Mid-event arc [1/8, 1/4): event `a` is sustaining (whole = [0, 1/2)), no onset.
  let sustaining_arc = @pattern.TimeSpan(
    @pattern.Rational(1L, 8L),
    @pattern.Rational(1L, 4L),
  )
  // Onset arc [3/8, 5/8): `a` is sustaining, `b` has onset at 1/2.
  let onset_arc = @pattern.TimeSpan(
    @pattern.Rational(3L, 8L),
    @pattern.Rational(5L, 8L),
  )
  for pb in [tracked.playback(), untracked.playback()] {
    let all_sustaining : Array[@pattern.Event[@pattern.ControlMap]] = []
    pb.query_for_entry_into(
      0,
      sustaining_arc,
      at~,
      (ev, _, _, _) => ev,
      all_sustaining,
    )
    let expected_sustaining = pb.query_for_entry(0, sustaining_arc, at~, (
      ev,
      _,
      _,
      _,
    ) => ev)
    assert_eq(all_sustaining.length(), 1)
    assert_eq(expected_sustaining.length(), 1)
    assert_eq(all_sustaining[0].whole, expected_sustaining[0].whole)
    assert_eq(all_sustaining[0].part, expected_sustaining[0].part)
    assert_eq(all_sustaining[0].value, expected_sustaining[0].value)

    let onsets_sustaining : Array[@pattern.Event[@pattern.ControlMap]] = []
    pb.query_for_entry_into(
      0,
      sustaining_arc,
      at~,
      onsets_only=true,
      (ev, _, _, _) => ev,
      onsets_sustaining,
    )
    assert_eq(onsets_sustaining.length(), 0)

    let onsets_crossing : Array[@pattern.Event[@pattern.ControlMap]] = []
    pb.query_for_entry_into(
      0,
      onset_arc,
      at~,
      onsets_only=true,
      (ev, _, _, _) => ev,
      onsets_crossing,
    )
    assert_eq(onsets_crossing.length(), 1)
    assert_eq(
      onsets_crossing[0].whole,
      Some(
        @pattern.TimeSpan(@pattern.Rational(1L, 2L), @pattern.Rational(1L, 1L)),
      ),
    )
  }
}

///|
test "Rational::compare_fraction handles Int64 extremes without overflow" {
  let min_i64 = -9223372036854775808L
  let max_i64 = 9223372036854775807L
  assert_eq(@pattern.Rational(min_i64, 1L).compare_fraction(min_i64, 1L), 0)
  assert_eq(@pattern.Rational(min_i64, 1L).compare_fraction(min_i64, 2L), -1)
  assert_eq(@pattern.Rational(min_i64, 2L).compare_fraction(min_i64, 1L), 1)
  assert_eq(@pattern.Rational(min_i64, 3L).compare_fraction(min_i64, 5L), -1)
  assert_eq(@pattern.Rational(min_i64, max_i64).compare_fraction(-1L, 1L), -1)
  assert_eq(
    @pattern.Rational(min_i64, max_i64).compare_fraction(
      min_i64 + 1L,
      max_i64 - 1L,
    ),
    1,
  )
  assert_eq(@pattern.Rational(max_i64, 1L).compare_fraction(max_i64, 1L), 0)
  assert_eq(
    @pattern.Rational(max_i64, max_i64 - 1L).compare_fraction(1L, 1L),
    1,
  )
}

///|
test "panic Rational::compare_fraction rejects zero denominator" {
  ignore(@pattern.Rational(1L, 2L).compare_fraction(1L, 0L))
}

///|
test "panic Rational::compare_fraction rejects negative denominator" {
  ignore(@pattern.Rational(1L, 2L).compare_fraction(1L, -2L))
}
