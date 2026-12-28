///|
test "ParamSchema handles empty, 65 onset + 41 follow controls, and sparse high IDs without huge allocation" {
  let base = score_controls.length()
  let empty_schema = param_schema([])
  assert_eq(empty_schema.direct.length(), 0)
  assert_eq(empty_schema.follow_count, 0)
  assert_eq(schema_slot_count(empty_schema), base)
  assert_eq(
    schema_slot_of_encoded(
      empty_schema,
      @control.Control::OnsetParam(0, instrument=0).encode(),
    ),
    -1,
  )
  assert_eq(
    schema_slot_of(empty_schema, @control.Control::Gain),
    @control.Control::Gain.encode(),
  )

  // 65 onset + 41 follow controls stay direct-indexed in O(1), with follow params packed first
  let dense_arr : Array[@control.Control] = []
  for i in 0..<65 {
    dense_arr.push(@control.Control::OnsetParam(i, instrument=3))
  }
  for i in 0..<41 {
    dense_arr.push(@control.Control::FollowParam(i, instrument=3))
  }
  let dense_schema = param_schema(ReadOnlyArray::from_array(dense_arr))
  assert_true(dense_schema.direct.length() <= DIRECT_PARAM_SLOT_CAP)
  assert_eq(dense_schema.follow_count, 41)
  assert_eq(schema_slot_count(dense_schema) - base, 106)
  for i in 0..<41 {
    assert_eq(
      schema_slot_of(
        dense_schema,
        @control.Control::FollowParam(i, instrument=3),
      ),
      base + i,
    )
  }
  for i in 0..<65 {
    assert_eq(
      schema_slot_of(
        dense_schema,
        @control.Control::OnsetParam(i, instrument=3),
      ),
      base + 41 + i,
    )
  }
  assert_eq(
    schema_slot_of(dense_schema, @control.Control::OnsetParam(65, instrument=3)),
    -1,
  )

  // Sparse high IDs up to MAX_PARAM_INDICES - 1 do not blow up table size
  let sparse_params : ReadOnlyArray[@control.Control] = [
    @control.Control::OnsetParam(0, instrument=12),
    @control.Control::OnsetParam(500000, instrument=12),
    @control.Control::FollowParam(@control.MAX_PARAM_INDICES - 1, instrument=12),
  ]
  let sparse_schema = param_schema(sparse_params)
  assert_eq(sparse_schema.direct.length(), 1)
  assert_eq(sparse_schema.follow_count, 1)
  assert_eq(schema_slot_count(sparse_schema) - base, 3)
  assert_eq(
    schema_slot_of(
      sparse_schema,
      @control.Control::FollowParam(
        @control.MAX_PARAM_INDICES - 1,
        instrument=12,
      ),
    ),
    base,
  )
  assert_eq(
    schema_slot_of(
      sparse_schema,
      @control.Control::OnsetParam(0, instrument=12),
    ),
    base + 1,
  )
  assert_eq(
    schema_slot_of(
      sparse_schema,
      @control.Control::OnsetParam(500000, instrument=12),
    ),
    base + 2,
  )
  assert_eq(
    schema_slot_of(
      sparse_schema,
      @control.Control::OnsetParam(500001, instrument=12),
    ),
    -1,
  )
}

///|
test "ParamSchema rejects wrong-instrument lookups and matches 128-bit mask capacity" {
  assert_eq(score_controls.length() + max_follow_slots, FOLLOWER_MASK_BITS)
  assert_eq(max_follow_slots, 105)
  let schema = param_schema([
    @control.Control::FollowParam(0, instrument=2),
    @control.Control::OnsetParam(0, instrument=2),
  ])
  assert_true(
    schema_slot_of(schema, @control.Control::FollowParam(0, instrument=2)) >= 0,
  )
  assert_eq(
    schema_slot_of(schema, @control.Control::FollowParam(0, instrument=9)),
    -1,
  )
  assert_eq(
    schema_slot_of(schema, @control.Control::OnsetParam(0, instrument=9)),
    -1,
  )
}

///|
test "panic param_schema rejects mixing different instruments" {
  ignore(
    param_schema([
      @control.Control::FollowParam(0, instrument=1),
      @control.Control::FollowParam(1, instrument=2),
    ]),
  )
}

///|
test "panic param_schema rejects more than 105 follow params" {
  let params : Array[@control.Control] = []
  for i in 0..<=max_follow_slots {
    params.push(@control.Control::FollowParam(i, instrument=2))
  }
  ignore(param_schema(ReadOnlyArray::from_array(params)))
}
