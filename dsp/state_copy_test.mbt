///|
test "copied envelope history retains destination timing" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(1000.0),
    block_size=16,
  )
  let old = adsr(100.0, 100.0, 0.5, 100.0)
  let next = adsr(200.0, 200.0, 0.25, 200.0)
  old.gate_on()
  for _ in 0..<10 {
    ignore(old.tick(context))
  }
  next.copy_state_from(old)
  let before = next.level()
  ignore(old.tick(context))
  assert_true((next.tick(context) - (before + 0.005)).abs() < 0.000000000001)
  old.gate_off()
  assert_true(next.stage() is @dsp.EnvStage::Attack)
}

///|
test "copied delay history retains destination settings and storage ownership" {
  let old = delay_line(8, 1)
  let next = delay_line(8, 3, feedback=0.5)
  for sample in [1.0, 2.0, 3.0, 4.0] {
    ignore(old.tick(sample))
  }
  assert_true(next.copy_state_from(old))
  // Old graph writes must not alter the destination ring.
  for _ in 0..<16 {
    ignore(old.tick(99.0))
  }
  assert_eq(next.tick(0.0), 2.0)
  assert_eq(next.tick(0.0), 3.0)
  assert_eq(next.tick(0.0), 4.0)
  assert_eq(next.tick(0.0), 1.0)
  let incompatible = delay_line(4, 1)
  assert_false(incompatible.copy_state_from(next))
  assert_eq(incompatible.tick(0.0), 0.0)
}
