///|
test "route_work and plan_follows agree across dynamic, static, duplicate, and non-following keys" {
  // Minimal score image with three linked route entries:
  //   signal_node @ 1: tag=9 (dynamic signal provider)
  //   op_gain     @ 4:  tag=25, arity=2, signal=1, key=Gain,   cost=3
  //   op_pan      @ 14: tag=25, arity=2, signal=1, key=Pan,    cost=5
  //   op_static   @ 24: tag=25, arity=1, inline f64, key=Pan (static override)
  //   route chain @ -34 -> 38 -> 42 -> 0
  let w = FixedArray::make(48, 0)
  w[1] = 9
  // op_gain @ 4
  w[4] = 25
  w[5] = 2
  w[6] = 1
  w[9] = 1
  w[10] = @control.Control::Gain.encode()
  w[11] = 3
  // op_pan @ 14
  w[14] = 25
  w[15] = 2
  w[16] = 1
  w[19] = 1
  w[20] = @control.Control::Pan.encode()
  w[21] = 5
  // op_static @ 24 (1-edge inline fixed Pan override resets dynamic=false)
  w[24] = 25
  w[25] = 1
  w[26] = 3
  w[31] = @control.Control::Pan.encode()
  // route chain starting at -34
  w[34] = 38
  w[35] = 4
  w[36] = 0
  w[38] = 42
  w[39] = 14
  w[40] = 0
  w[42] = 0
  w[43] = 24
  w[44] = 0
  let route = -34
  let key_sets : Array[ReadOnlyArray[@control.Control]] = [
    [],
    [@control.Gain],
    [@control.Pan],
    [@control.Gain, @control.Pan],
    [@control.Gain, @control.Gain, @control.Pan, @control.Pan],
    @control.Control::all(),
  ]
  for keys in key_sets {
    let f = follower()
    plan_follows(f, Local(w), route, keys, param_schema(keys))
    assert_eq(route_work(w, route, keys), f.work)
  }
  // Sanity: dynamic Gain contributes positive work; static-overridden Pan contributes 0.
  assert_true(route_work(w, route, [@control.Gain]) > 0)
  assert_eq(route_work(w, route, [@control.Pan]), 0)
}

///|
test "ParamSchema and 2-word Follower mask support 105 follow params and sparse high IDs" {
  // Build a minimal score image with two dynamic FollowParams:
  //   - id=41 (previously aborted at id >= 41)
  //   - id=MAX_PARAM_INDICES - 1 (sparse high ID)
  let key_41 = @control.Control::FollowParam(41, instrument=2)
  let key_sparse = @control.Control::FollowParam(
    @control.MAX_PARAM_INDICES - 1,
    instrument=2,
  )
  let w = FixedArray::make(48, 0)
  w[1] = 9 // signal provider
  // op_41 @ 4
  w[4] = 25
  w[5] = 2
  w[6] = 1
  w[9] = 1
  w[10] = key_41.encode()
  w[11] = 3
  // op_sparse @ 14
  w[14] = 25
  w[15] = 2
  w[16] = 1
  w[19] = 1
  w[20] = key_sparse.encode()
  w[21] = 5
  // route chain @ -34 -> 38 -> 0
  w[34] = 38
  w[35] = 4
  w[36] = 0
  w[38] = 0
  w[39] = 14
  w[40] = 0
  let route = -34

  // Build 105 follow params (0..103 + sparse high ID) + 10 onset params
  let all_params : Array[@control.Control] = []
  for i in 0..<104 {
    all_params.push(@control.Control::FollowParam(i, instrument=2))
  }
  all_params.push(key_sparse)
  for i in 0..<10 {
    all_params.push(@control.Control::OnsetParam(i, instrument=2))
  }
  let ro_params = ReadOnlyArray::from_array(all_params)
  let schema = param_schema(ro_params)
  assert_eq(schema.follow_count, 105)
  assert_eq(schema_slot_count(schema) - score_controls.length(), 115)
  assert_eq(schema_slot_count(schema), score_controls.length() + 115)
  assert_true(schema.direct.length() <= DIRECT_PARAM_SLOT_CAP)

  // FollowParams packed in 23 ..< 128; OnsetParams in 128 ..< 138
  let slot_41 = schema_slot_of(schema, key_41)
  let slot_sparse = schema_slot_of(schema, key_sparse)
  assert_eq(slot_41, score_controls.length() + 41)
  assert_eq(slot_sparse, score_controls.length() + 104)
  assert_eq(slot_sparse, 127)
  assert_eq(
    schema_slot_of(schema, @control.Control::OnsetParam(0, instrument=2)),
    score_controls.length() + 105,
  )

  let f = follower()
  plan_follows(f, Local(w), route, ro_params, schema)
  assert_eq(route_work(w, route, ro_params), f.work)
  assert_true(f.work > 0)
  assert_true(follows(f, key_41))
  assert_true(follows(f, key_sparse))
  assert_true(has_mask_bit(f.keys_lo, f.keys_hi, slot_41))
  assert_true(has_mask_bit(f.keys_lo, f.keys_hi, slot_sparse))
  assert_false(follows(f, @control.Control::FollowParam(0, instrument=2)))
  assert_false(follows(f, @control.Control::OnsetParam(0, instrument=2)))
  assert_false(follows(f, @control.Control::FollowParam(41, instrument=9)))
  assert_false(
    follows(
      f,
      @control.Control::FollowParam(
        @control.MAX_PARAM_INDICES - 1,
        instrument=9,
      ),
    ),
  )
}
