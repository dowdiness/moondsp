///|
test "ControlMap set and merge return new immutable maps" {
  let base = @pattern.ControlMap::single(Note, 60.0)
  let with_lpf = base.set(LowpassCutoff, 800.0).set(LowpassResonance, 2.0)
  let merged = with_lpf.merge(
    @pattern.ControlMap::single(HighpassCutoff, 120.0).set(
      HighpassResonance,
      0.5,
    ),
  )
  @debug.assert_eq(base.get(LowpassCutoff), None)
  @debug.assert_eq(merged.get(Note), Some(60.0))
  @debug.assert_eq(merged.get(LowpassCutoff), Some(800.0))
  @debug.assert_eq(merged.get(LowpassResonance), Some(2.0))
  @debug.assert_eq(merged.get(HighpassCutoff), Some(120.0))
  @debug.assert_eq(merged.get(HighpassResonance), Some(0.5))
}

///|
test "sequence c3 e3 g3 fast 2 produces 6 events" {
  let pat = @pattern.sequence([
    @pattern.Pat::pure(@pattern.ControlMap::single(Note, 48.0)),
    @pattern.Pat::pure(@pattern.ControlMap::single(Note, 52.0)),
    @pattern.Pat::pure(@pattern.ControlMap::single(Note, 55.0)),
  ]).fast(times(2))
  let events = pat.query(span(0, 1, 1, 1))
  @debug.assert_eq(events.length(), 6)
  @debug.assert_eq(events[0].value.get(Note), Some(48.0))
  @debug.assert_eq(events[1].value.get(Note), Some(52.0))
  @debug.assert_eq(events[2].value.get(Note), Some(55.0))
  @debug.assert_eq(events[3].value.get(Note), Some(48.0))
  @debug.assert_eq(events[4].value.get(Note), Some(52.0))
  @debug.assert_eq(events[5].value.get(Note), Some(55.0))
  @debug.assert_eq(events[0].part.start, @time.Rational(0L, 1L))
  @debug.assert_eq(events[0].part.end, @time.Rational(1L, 6L))
  @debug.assert_eq(events[5].part.start, @time.Rational(5L, 6L))
  @debug.assert_eq(events[5].part.end, @time.Rational(1L, 1L))
}

///|
test "ControlMap::from_iter handles empty, multi-key, and last-wins overrides" {
  let empty = @pattern.ControlMap::from_iter([].iter())
  @debug.assert_eq(empty, @pattern.ControlMap::empty())
  @debug.assert_eq(empty.entries().length(), 0)

  let built = @pattern.ControlMap::from_iter(
    [
      (@control.Control::Gain, 0.5),
      (@control.Control::Pan, -0.25),
      (@control.Control::LowpassCutoff, 1200.0),
      (@control.Control::Gain, 0.9),
    ].iter(),
  )
  @debug.assert_eq(built.entries().length(), 3)
  @debug.assert_eq(built.get(Gain), Some(0.9))
  @debug.assert_eq(built.get(Pan), Some(-0.25))
  @debug.assert_eq(built.get(LowpassCutoff), Some(1200.0))
}
