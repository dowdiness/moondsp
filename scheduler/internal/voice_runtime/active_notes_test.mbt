///|
test "OpenUnitRatio::from_double accepts strictly open (0, 1) and rejects boundary or non-finite values" {
  assert_true(@voice_runtime.OpenUnitRatio::from_double(0.0) is None)
  assert_true(@voice_runtime.OpenUnitRatio::from_double(-0.0) is None)
  assert_true(@voice_runtime.OpenUnitRatio::from_double(1.0) is None)
  assert_true(@voice_runtime.OpenUnitRatio::from_double(-0.25) is None)
  assert_true(@voice_runtime.OpenUnitRatio::from_double(1.25) is None)
  assert_true(@voice_runtime.OpenUnitRatio::from_double(0.0 / 0.0) is None)
  assert_true(@voice_runtime.OpenUnitRatio::from_double(1.0 / 0.0) is None)
  assert_true(@voice_runtime.OpenUnitRatio::from_double(-1.0 / 0.0) is None)

  let half = @voice_runtime.OpenUnitRatio::from_double(0.5).unwrap()
  assert_eq(half.value(), 0.5)
  let fine = @voice_runtime.OpenUnitRatio::from_double(0.88).unwrap()
  assert_eq(fine.value(), 0.88)
}

///|
test "scaled_gate_end scales positive spans and guards non-positive durations" {
  let half = @voice_runtime.OpenUnitRatio::from_double(0.5).unwrap()
  let ratio88 = @voice_runtime.OpenUnitRatio::from_double(0.88).unwrap()
  assert_eq(@voice_runtime.scaled_gate_end(100L, 1100L, half), 600L)
  assert_eq(@voice_runtime.scaled_gate_end(0L, 96000L, ratio88), 84480L)
  assert_eq(@voice_runtime.scaled_gate_end(500L, 500L, half), 500L)
  assert_eq(@voice_runtime.scaled_gate_end(500L, 400L, half), 500L)
}
