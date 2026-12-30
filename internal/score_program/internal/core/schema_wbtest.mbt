///|
test "Schema handles empty, 65 onset + 41 follow controls, and sparse high IDs without huge allocation" {
  let base = score_controls.length()
  let empty_schema = Schema([])
  assert_eq(empty_schema.direct.length(), 0)
  assert_eq(empty_schema.follow_count, 0)
  assert_eq(empty_schema.length(), base)
  assert_eq(
    empty_schema.slot_of_encoded(
      @control.Control::OnsetParam(0, instrument=0).encode(),
    ),
    None,
  )
  assert_eq(
    empty_schema.slot(@control.Control::Gain),
    Some(@control.Control::Gain.encode()),
  )

  // 65 onset + 41 follow controls stay direct-indexed in O(1), with follow params packed first
  let dense_arr : Array[@control.Control] = []
  for i in 0..<65 {
    dense_arr.push(@control.Control::OnsetParam(i, instrument=3))
  }
  for i in 0..<41 {
    dense_arr.push(@control.Control::FollowParam(i, instrument=3))
  }
  let dense_schema = Schema(ReadOnlyArray::from_array(dense_arr))
  assert_true(dense_schema.direct.length() <= DIRECT_PARAM_SLOT_CAP)
  assert_eq(dense_schema.follow_count, 41)
  assert_eq(dense_schema.length() - base, 106)
  for i in 0..<41 {
    assert_eq(
      dense_schema.slot(@control.Control::FollowParam(i, instrument=3)),
      Some(base + i),
    )
  }
  for i in 0..<65 {
    assert_eq(
      dense_schema.slot(@control.Control::OnsetParam(i, instrument=3)),
      Some(base + 41 + i),
    )
  }
  assert_eq(
    dense_schema.slot(@control.Control::OnsetParam(65, instrument=3)),
    None,
  )

  // Sparse high IDs up to MAX_PARAM_INDICES - 1 do not blow up table size
  let sparse_params : ReadOnlyArray[@control.Control] = [
    @control.Control::OnsetParam(0, instrument=12),
    @control.Control::OnsetParam(500000, instrument=12),
    @control.Control::FollowParam(@control.MAX_PARAM_INDICES - 1, instrument=12),
  ]
  let sparse_schema = Schema(sparse_params)
  assert_eq(sparse_schema.direct.length(), 1)
  assert_eq(sparse_schema.follow_count, 1)
  assert_eq(sparse_schema.length() - base, 3)
  assert_eq(
    sparse_schema.slot(
      @control.Control::FollowParam(
        @control.MAX_PARAM_INDICES - 1,
        instrument=12,
      ),
    ),
    Some(base),
  )
  assert_eq(
    sparse_schema.slot(@control.Control::OnsetParam(0, instrument=12)),
    Some(base + 1),
  )
  assert_eq(
    sparse_schema.slot(@control.Control::OnsetParam(500000, instrument=12)),
    Some(base + 2),
  )
  assert_eq(
    sparse_schema.slot(@control.Control::OnsetParam(500001, instrument=12)),
    None,
  )
}

///|
test "Schema rejects wrong-instrument lookups, and a set has room for all that is followed" {
  // `reaches_past_effects` looks for the controls that every instrument has in one word.
  assert_true(score_controls.length() <= 64)
  assert_true(
    score_controls.length() + @control.MAX_FOLLOW_PARAMS <= CONTROL_SET_LIMIT,
  )
  let schema = Schema([
    @control.Control::FollowParam(0, instrument=2),
    @control.Control::OnsetParam(0, instrument=2),
  ])
  assert_true(
    schema.slot(@control.Control::FollowParam(0, instrument=2)) is Some(_),
  )
  assert_eq(schema.slot(@control.Control::FollowParam(0, instrument=9)), None)
  assert_eq(schema.slot(@control.Control::OnsetParam(0, instrument=9)), None)
}

///|
test "panic param_schema rejects mixing different instruments" {
  ignore(
    Schema([
      @control.Control::FollowParam(0, instrument=1),
      @control.Control::FollowParam(1, instrument=2),
    ]),
  )
}

///|
test "panic param_schema rejects more than 128 follow params" {
  let params : Array[@control.Control] = []
  for i in 0..<=@control.MAX_FOLLOW_PARAMS {
    params.push(@control.Control::FollowParam(i, instrument=2))
  }
  ignore(Schema(ReadOnlyArray::from_array(params)))
}
