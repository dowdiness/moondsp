///|
test "name_position is the position of a name, and None for a missing one" {
  let names : FixedArray[String] = ["a", "b", "c"]
  @debug.assert_eq(@model.name_position(names, "a"), Some(0))
  @debug.assert_eq(@model.name_position(names, "c"), Some(2))
  @debug.assert_eq(@model.name_position(names, "d"), None)
  @debug.assert_eq(@model.name_position([], "a"), None)
}

///|
test "a delay time's domain at a rate holds a line of at most MAX_DELAY_SAMPLES" {
  for hz in [1.0, 44100.0, 48000.0, 192000.0] {
    let rate = @dsp.SampleRate(hz)
    let fits = @model.ParamDomain::DelayTime(@model.MAX_DELAY_SAMPLES / hz)
    let over = @model.ParamDomain::DelayTime(
      (@model.MAX_DELAY_SAMPLES + 1.0) / hz,
    )
    assert_true(fits.contains(0.0, rate))
    assert_true(over.contains_at_some_rate(0.0))
    assert_false(over.contains(0.0, rate))
  }
  let huge = @model.ParamDomain::DelayTime(1.0e300)
  assert_true(huge.contains_at_some_rate(0.0))
  assert_false(huge.contains(0.0, @dsp.SampleRate(1.0)))
}
