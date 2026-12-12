///|
test "copied envelope history retains destination timing" {
  let old = envelope(100, 100, 0.5, 100)
  let next = envelope(200, 200, 0.25, 200)
  old.gate_on()
  for _ in 0..<10 {
    ignore(old.tick())
  }
  next.copy_state_from(old)
  // From the copied 0.1, 9/10 of the destination's 200-sample attack is
  // left: 180 samples, the last on 1.
  assert_true((next.level() - 0.1).abs() < 1.0e-6)
  ignore(old.tick())
  old.gate_off()
  let attack = Array::makei(180, _ => next.tick())
  assert_true(attack[0] > 0.1 && attack[0] < 0.11)
  assert_eq(attack[179], 1.0)
  assert_true(next.stage() is @dsp.EnvStage::Decay)
}

///|
test "copied delay history retains destination settings and storage ownership" {
  let old = delay_line(8, 1)
  let next = delay_line(8, 3, feedback=0.5)
  let samples : Array[Float] = [1.0, 2.0, 3.0, 4.0]
  for sample in samples {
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
