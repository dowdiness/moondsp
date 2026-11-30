///|
test "tick_source gives 0.0 for bad input and leaves the oscillator alone" {
  let source = DemoSource()
  let bad : Array[(Double, Double)] = [
    (0.0 / 0.0, 48000.0),
    (1.0 / 0.0, 48000.0),
    (440.0, 0.0),
    (440.0, -48000.0),
    (440.0, 0.0 / 0.0),
    (1.0e308, 1.0e-308),
  ]
  for input in bad {
    let (freq_hz, sample_rate) = input
    assert_eq(source.tick_source(source_id=1, freq_hz~, sample_rate~), 0.0)
  }
  assert_eq(source.oscillator.phase(), 0.0)
  // The next valid call plays normally: a saw starts at -1.
  assert_eq(
    source.tick_source(source_id=1, freq_hz=440.0, sample_rate=48000.0),
    -1.0,
  )
  assert_eq(source.oscillator.phase(), 440.0 / 48000.0)
}

///|
test "tick_source noise gives 0.0 for a bad sample rate" {
  let source = DemoSource()
  assert_eq(
    source.tick_source(source_id=4, freq_hz=440.0, sample_rate=0.0),
    0.0,
  )
}
