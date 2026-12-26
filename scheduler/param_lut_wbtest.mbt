///|
test "ParamLut handles empty, dense, and sparse high parameter IDs in O(1)" {
  // Empty pool
  let empty = ParamLut::build(FixedArray::make(0, @control.Control::Gain))
  assert_eq(
    empty.lookup(@control.Control::OnsetParam(0, instrument=0).encode()),
    -1,
  )

  // Dense 32 params (mixed OnsetParam and FollowParam)
  let dense = FixedArray::makei(32, i => {
    if i % 2 == 0 {
      @control.Control::FollowParam(i, instrument=7)
    } else {
      @control.Control::OnsetParam(i, instrument=7)
    }
  })
  let dense_lut = ParamLut::build(dense)
  for i in 0..<32 {
    assert_eq(dense_lut.lookup(dense[i].encode()), i)
  }
  assert_eq(
    dense_lut.lookup(@control.Control::FollowParam(0, instrument=8).encode()),
    -1,
  )
  assert_eq(
    dense_lut.lookup(@control.Control::OnsetParam(0, instrument=7).encode()),
    -1,
  )

  // Sparse high IDs up to MAX_PARAM_INDICES - 1
  let sparse : FixedArray[@control.Control] = [
    @control.Control::OnsetParam(0, instrument=32),
    @control.Control::FollowParam(10000, instrument=32),
    @control.Control::OnsetParam(500000, instrument=32),
    @control.Control::FollowParam(1048575, instrument=32),
  ]
  let sparse_lut = ParamLut::build(sparse)
  for i in 0..<sparse.length() {
    assert_eq(sparse_lut.lookup(sparse[i].encode()), i)
  }
  assert_eq(
    sparse_lut.lookup(
      @control.Control::OnsetParam(10000, instrument=32).encode(),
    ),
    -1,
  )
}
