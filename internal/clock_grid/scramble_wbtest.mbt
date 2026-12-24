///|
test "scramble_target maps 53-bit extremes cleanly into 0..<slots" {
  assert_eq(scramble_target(0UL, 4L), 0L)
  assert_eq(scramble_target((1UL << 53) - 1UL, 4L), 3L)
  assert_eq(scramble_target(1UL << 52, 4L), 2L)
  assert_eq(scramble_target((1UL << 53) - 1UL, 1L), 0L)
}

///|
test "uniform_slot_index respects half-open and before boundaries" {
  let pos = Position()
  pos.mixed(0L, 1L, 4L)
  assert_eq(uniform_slot_index(pos, 4, false), 1)
  assert_eq(uniform_slot_index(pos, 4, true), 0)
  pos.mixed(0L, 0L, 1L)
  assert_eq(uniform_slot_index(pos, 4, false), 0)
  assert_eq(uniform_slot_index(pos, 4, true), 3)
}
