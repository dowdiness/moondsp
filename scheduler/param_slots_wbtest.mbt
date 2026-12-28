///|
test "param slot table handles empty, 64/65 onset controls, and sparse high IDs without huge allocation" {
  let empty_params : FixedArray[@control.Control] = []
  let empty_slots = build_param_slots(empty_params)
  assert_eq(empty_slots.length(), 0)
  assert_eq(
    lookup_param_slot(
      empty_slots,
      empty_params,
      @control.Control::OnsetParam(0, instrument=0).encode(),
    ),
    -1,
  )

  // 65 onset + 41 follow controls stay direct-indexed in O(1)
  let dense_arr : Array[@control.Control] = []
  for i in 0..<65 {
    dense_arr.push(@control.Control::OnsetParam(i, instrument=3))
  }
  for i in 0..<41 {
    dense_arr.push(@control.Control::FollowParam(i, instrument=3))
  }
  let dense_params = FixedArray::from_array(dense_arr[:])
  let dense_slots = build_param_slots(dense_params)
  assert_true(dense_slots.length() <= DIRECT_PARAM_SLOT_CAP)
  for i, p in dense_params {
    assert_eq(lookup_param_slot(dense_slots, dense_params, p.encode()), i)
  }
  assert_eq(
    lookup_param_slot(
      dense_slots,
      dense_params,
      @control.Control::OnsetParam(65, instrument=3).encode(),
    ),
    -1,
  )

  // Sparse high IDs up to MAX_PARAM_INDICES - 1 do not blow up table size
  let sparse_params : FixedArray[@control.Control] = [
    @control.Control::OnsetParam(0, instrument=12),
    @control.Control::OnsetParam(500000, instrument=12),
    @control.Control::FollowParam(@control.MAX_PARAM_INDICES - 1, instrument=12),
  ]
  let sparse_slots = build_param_slots(sparse_params)
  assert_eq(sparse_slots.length(), 1)
  for i, p in sparse_params {
    assert_eq(lookup_param_slot(sparse_slots, sparse_params, p.encode()), i)
  }
  assert_eq(
    lookup_param_slot(
      sparse_slots,
      sparse_params,
      @control.Control::OnsetParam(500001, instrument=12).encode(),
    ),
    -1,
  )
}
