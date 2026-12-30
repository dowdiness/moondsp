///|
test "scramble_offset maps 53-bit extremes cleanly and gates on threshold" {
  let one = 1UL << 53
  assert_eq(
    scramble_offset(
      slot=1L,
      slots=4L,
      threshold=one,
      jump_draw=0UL,
      target_draw=0UL,
    ),
    -1L,
  )
  assert_eq(
    scramble_offset(
      slot=1L,
      slots=4L,
      threshold=one,
      jump_draw=0UL,
      target_draw=one - 1UL,
    ),
    2L,
  )
  assert_eq(
    scramble_offset(
      slot=2L,
      slots=4L,
      threshold=0UL,
      jump_draw=0UL,
      target_draw=one - 1UL,
    ),
    0L,
  )
  assert_eq(
    scramble_offset(
      slot=2L,
      slots=4L,
      threshold=100UL,
      jump_draw=100UL,
      target_draw=0UL,
    ),
    0L,
  )
}

///|
test "uniform_slot_index respects half-open and before boundaries" {
  let pos = Position()
  pos.set_cycle(0L, 1L, 4L)
  assert_eq(uniform_slot_index(pos, 4, After), 1)
  assert_eq(uniform_slot_index(pos, 4, Before), 0)
  pos.set_cycle(0L, 0L, 1L)
  assert_eq(uniform_slot_index(pos, 4, After), 0)
  assert_eq(uniform_slot_index(pos, 4, Before), 3)
}
