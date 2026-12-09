///|
test "copied envelope history retains destination timing" {
  let old = adsr(100.0, 100.0, 0.5, 100.0)
  let next = adsr(200.0, 200.0, 0.25, 200.0)
  old.gate_on()
  for _ in 0..<10 {
    ignore(old.tick())
  }
  next.copy_state_from(old)
  let before = next.level()
  ignore(old.tick())
  assert_eq(next.tick(), Float::from_double(before + 0.005))
  assert_eq(next.level(), before + 0.005)
  old.gate_off()
  assert_true(next.stage() is @dsp.EnvStage::Attack)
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
