///|
fn assert_traces_match(
  expr : PatternExpr,
  anchors : SourceAnchors,
  source : @identity.SourceAtomId,
) -> Unit raise {
  let doc = expr.to_doc(anchors~)
  let snapshot = doc.lower_tracked()
  let expected = snapshot.control_traces(source)
  let actual = expr.control_traces(source, anchors~)
  assert_eq(actual.length(), expected.length())
  let sample_times : Array[@time.Rational] = [
    @time.Rational::from_int(0),
    @time.Rational(1L, 4L),
    @time.Rational(1L, 3L),
    @time.Rational(1L, 2L),
    @time.Rational(3L, 4L),
    @time.Rational::from_int(1),
    @time.Rational(5L, 4L),
    @time.Rational(3L, 2L),
    @time.Rational::from_int(2),
    @time.Rational(5L, 2L),
    @time.Rational::from_int(3),
  ]
  for i in 0..<expected.length() {
    assert_eq(actual[i].period(), expected[i].period())
    assert_eq(actual[i].change_end(), expected[i].change_end())
    assert_eq(actual[i].tail_period(), expected[i].tail_period())
    for t in sample_times {
      assert_eq(actual[i].value_at(t).get(), expected[i].value_at(t).get())
      assert_eq(
        actual[i].value_before(t).get(),
        expected[i].value_before(t).get(),
      )
    }
  }
}

///|
test "PatternExpr::control_traces matches PatternDoc::lower_tracked across combinators" {
  let epoch = @identity.SourceEpoch::SourceEpoch(1L)
  let sig_a = @identity.SourceAtomId(epoch, 1)
  let sig_b = @identity.SourceAtomId(epoch, 2)
  let kick = PatternExpr(Play(@sound.Note(@sound.default_sound)))
  let two = @pattern.TimeScale(@time.Rational::from_int(2))
  let sine_lpf = Leaf(
    ControlInput::Signal(
      Sine,
      low=200.0,
      high=1200.0,
      rate=@pattern.TimeScale::unit(),
    ),
  )
  let ramp_gain = Leaf(ControlInput::Signal(Ramp, low=0.2, high=0.9, rate=two))
  let tri_gain = Leaf(
    ControlInput::Signal(
      Triangle,
      low=0.5,
      high=1.0,
      rate=@pattern.TimeScale::unit(),
    ),
  )

  let inner_gain = PatternExpr(ModulateControl(kick, ramp_gain, Common(Gain)))
  let outer_gain = PatternExpr(
    ModulateControl(inner_gain, tri_gain, Common(Gain)),
  )
  let filtered = PatternExpr(ModulateControl(outer_gain, sine_lpf, Common(Pan)))
  let juxed = PatternExpr(
    Jux(filtered, PatternExpr(Combine(Fast(filtered, two)))),
  )
  let sequenced = PatternExpr(
    Combine(
      Sequence([
        juxed,
        PatternExpr(
          Combine(
            Iter(PatternExpr(Combine(Reverse(filtered))), @time.CycleCount(3)),
          ),
        ),
      ]),
    ),
  )
  let every_expr = PatternExpr(
    Combine(
      Every(
        sequenced,
        PatternExpr(Combine(Slow(sequenced, two))),
        @time.CycleCount(2),
      ),
    ),
  )
  let root = PatternExpr(
    Combine(
      Stack([
        every_expr,
        PatternExpr(
          Combine(Euclid(filtered, @rhythm.Rhythm::euclid(pulses=3, steps=8))),
        ),
      ]),
    ),
  )
  let anchors = SourceAnchors()
  anchors.attach_atom(kick, @identity.SourceAtomId(epoch, 10))
  anchors.attach_signal(inner_gain, sig_a)
  anchors.attach_signal(filtered, sig_b)
  assert_traces_match(root, anchors, sig_a)
  assert_traces_match(root, anchors, sig_b)
}

///|
test "PatternExpr::control_traces matches on silent every and weighted slots" {
  let epoch = @identity.SourceEpoch::SourceEpoch(1L)
  let sig = @identity.SourceAtomId(epoch, 3)
  let two = @pattern.TimeScale(@time.Rational::from_int(2))
  let silent = PatternExpr(Combine(Silence))
  let sine = Leaf(
    ControlInput::Signal(
      Sine,
      low=0.0,
      high=1.0,
      rate=@pattern.TimeScale::unit(),
    ),
  )
  let modulated_silent = PatternExpr(ModulateControl(silent, sine, Common(Pan)))
  let silent_every = PatternExpr(
    Combine(
      Every(
        modulated_silent,
        PatternExpr(Combine(Fast(modulated_silent, two))),
        @time.CycleCount(2),
      ),
    ),
  )
  let note_leaf = PatternExpr(Play(@sound.Note(@sound.default_sound)))
  let weighted = PatternExpr(
    Combine(
      Weighted(@pattern.WeightedSlots([(silent_every, 1), (note_leaf, 2)])),
    ),
  )
  let anchors = SourceAnchors()
  anchors.attach_atom(note_leaf, @identity.SourceAtomId(epoch, 11))
  anchors.attach_signal(modulated_silent, sig)
  assert_traces_match(silent_every, anchors, sig)
  assert_traces_match(weighted, anchors, sig)
}
