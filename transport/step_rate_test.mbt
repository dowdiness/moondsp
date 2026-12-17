///|
test "a step rate reduces the fraction before checking the time range" {
  let dotted_eighths = @transport.StepRate(steps=16, cycles=3)
  assert_eq(@transport.StepRate(steps=32, cycles=6), dotted_eighths)
  assert_eq(dotted_eighths.steps, 16)
  assert_eq(dotted_eighths.cycles, 3)
  assert_eq(
    @transport.StepRate(steps=2147483647, cycles=2147483647),
    @transport.StepRate(steps=1),
  )
  assert_eq(@transport.StepRate(steps=65536).cycles, 1)
  assert_eq(@transport.StepRate(steps=1, cycles=65536).steps, 1)
  assert_eq(@transport.StepRate(steps=255, cycles=257).steps, 255)
}

///|
test "invalid step rates report the original arguments" {
  for
    (steps, cycles) in [
      (0, 1),
      (1, 0),
      (-1, 1),
      (1, -1),
      (0, 0),
      (65537, 1),
      (1, 65537),
      (131074, 2),
      (2147483647, 2147483646),
    ] {
    try @transport.StepRate(steps~, cycles~) catch {
      error => assert_eq(error, @transport.InvalidRate(steps, cycles))
    } noraise {
      _ => fail("accepted \{steps} steps in \{cycles} cycles")
    }
  }
}
