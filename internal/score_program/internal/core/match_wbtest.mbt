///|
test "all 257 predecessor codes decode without aliasing or reading dirty cells" {
  let active = FixedArray::makei(256, i => 3L * i.to_int64() + 1L)
  let next = FixedArray::make(256, -1L)
  let reversed = Predecessors(
    FixedArray::makei(256, i => (256 - i).to_uint16()),
  )
  assert_eq(inherit_ticks(reversed, active, next, 999L), 256)
  for i in 0..<256 {
    assert_eq(next[i], active[255 - i])
  }
  assert_eq(inherit_ticks(Predecessors([0]), active, next, 999L), 1)
  assert_eq(next[0], 999L)
  assert_eq(next[1], active[254])
}
