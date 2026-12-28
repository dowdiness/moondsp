///|
test "ParamSchema handles empty, 65 onset + 41 follow controls, and sparse high IDs without huge allocation" {
  let base = controls.length()
  let empty_schema = @read.param_schema([])
  assert_eq(@read.schema_direct_table_length(empty_schema), 0)
  assert_eq(@read.schema_param_count(empty_schema), 0)
  assert_eq(@read.schema_slot_count(empty_schema), base)
  assert_eq(
    @read.schema_slot_of_encoded(
      empty_schema,
      @control.Control::OnsetParam(0, instrument=0).encode(),
    ),
    -1,
  )
  assert_eq(
    @read.schema_slot_of(empty_schema, @control.Control::Gain),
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
  let dense_schema = @read.param_schema(ReadOnlyArray::from_array(dense_arr))
  assert_true(
    @read.schema_direct_table_length(dense_schema) <=
    @read.DIRECT_PARAM_SLOT_CAP,
  )
  assert_eq(@read.schema_follow_count(dense_schema), 41)
  assert_eq(@read.schema_param_count(dense_schema), 106)
  for i in 0..<41 {
    assert_eq(
      @read.schema_slot_of(
        dense_schema,
        @control.Control::FollowParam(i, instrument=3),
      ),
      base + i,
    )
  }
  for i in 0..<65 {
    assert_eq(
      @read.schema_slot_of(
        dense_schema,
        @control.Control::OnsetParam(i, instrument=3),
      ),
      base + 41 + i,
    )
  }
  assert_eq(
    @read.schema_slot_of(
      dense_schema,
      @control.Control::OnsetParam(65, instrument=3),
    ),
    -1,
  )

  // Sparse high IDs up to MAX_PARAM_INDICES - 1 do not blow up table size
  let sparse_params : ReadOnlyArray[@control.Control] = [
    @control.Control::OnsetParam(0, instrument=12),
    @control.Control::OnsetParam(500000, instrument=12),
    @control.Control::FollowParam(@control.MAX_PARAM_INDICES - 1, instrument=12),
  ]
  let sparse_schema = @read.param_schema(sparse_params)
  assert_eq(@read.schema_direct_table_length(sparse_schema), 1)
  assert_eq(@read.schema_follow_count(sparse_schema), 1)
  assert_eq(@read.schema_param_count(sparse_schema), 3)
  assert_eq(
    @read.schema_slot_of(
      sparse_schema,
      @control.Control::FollowParam(
        @control.MAX_PARAM_INDICES - 1,
        instrument=12,
      ),
    ),
    base,
  )
  assert_eq(
    @read.schema_slot_of(
      sparse_schema,
      @control.Control::OnsetParam(0, instrument=12),
    ),
    base + 1,
  )
  assert_eq(
    @read.schema_slot_of(
      sparse_schema,
      @control.Control::OnsetParam(500000, instrument=12),
    ),
    base + 2,
  )
  assert_eq(
    @read.schema_slot_of(
      sparse_schema,
      @control.Control::OnsetParam(500001, instrument=12),
    ),
    -1,
  )
}
