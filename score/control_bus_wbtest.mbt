///|
test "PatternExpr::control_traces extracts transformed signal traces per source atom" {
  let epoch = @identity.SourceEpoch::SourceEpoch(1L)
  let sig_a = @identity.SourceAtomId(epoch, 1)
  let sig_b = @identity.SourceAtomId(epoch, 2)
  let kick = PatternExpr(Play(@sound.Note(@sound.default_sound)))
  let two = @pattern.TimeScale(@time.Rational::from_int(2))
  let sine_pan = Leaf(
    ControlInput::Signal(
      Sine,
      low=-1.0,
      high=1.0,
      rate=@pattern.TimeScale::unit(),
    ),
  )
  let ramp_gain = Leaf(ControlInput::Signal(Ramp, low=0.2, high=0.9, rate=two))

  let inner_gain = PatternExpr(ModulateControl(kick, ramp_gain, Common(Gain)))
  let filtered = PatternExpr(ModulateControl(inner_gain, sine_pan, Common(Pan)))
  let juxed = PatternExpr(
    Jux(filtered, PatternExpr(Combine(Fast(filtered, two)))),
  )
  let anchors = SourceAnchors()
  anchors.attach_atom(kick, @identity.SourceAtomId(epoch, 10))
  anchors.attach_signal(inner_gain, sig_a)
  anchors.attach_signal(filtered, sig_b)

  let gain_traces = juxed.control_traces(sig_a, anchors~)
  let pan_traces = juxed.control_traces(sig_b, anchors~)
  assert_eq(gain_traces.length(), 2)
  assert_eq(pan_traces.length(), 2)
  assert_eq(gain_traces[0].value_at(@time.Rational::zero()).get(), Some(0.2))
  assert_eq(gain_traces[0].value_at(@time.Rational(1L, 4L)).get(), Some(0.55))
  assert_eq(gain_traces[1].value_at(@time.Rational(1L, 4L)).get(), Some(0.9))
  assert_eq(pan_traces[0].period(), Some(@pattern.Period::one()))
  assert_eq(
    pan_traces[1].period(),
    Some(@pattern.Period(@time.Rational(1L, 2L))),
  )
}

///|
test "PatternExpr::control_traces resolves signal bus on silent every and weighted slots" {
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
  assert_eq(silent_every.control_traces(sig, anchors~).length(), 1)
  assert_eq(weighted.control_traces(sig, anchors~).length(), 1)
}
