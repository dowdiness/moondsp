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

///|
test "#803 phase 1: sparse raw IDs (40, 41, >DIRECT_PARAM_SLOT_CAP, MAX_PARAM_INDICES-1) match equivalent dense bank" {
  // Four simultaneous follow controls only, comparing sparse raw IDs against an
  // equivalent dense bank (0..3). `id = 600` has local_slot = 1201 > DIRECT_PARAM_SLOT_CAP (1024).
  let sparse_id_beyond_cap = DIRECT_PARAM_SLOT_CAP / 2 + 88 // 600 -> local_slot 1201
  assert_true(sparse_id_beyond_cap * 2 + 1 >= DIRECT_PARAM_SLOT_CAP)
  let sparse_local_slots : ReadOnlyArray[@control.Control] = [
    @control.Control::FollowParam(40, instrument=5),
    @control.Control::FollowParam(41, instrument=5),
    @control.Control::FollowParam(sparse_id_beyond_cap, instrument=5),
    @control.Control::FollowParam(@control.MAX_PARAM_INDICES - 1, instrument=5),
  ]
  let dense_keys : ReadOnlyArray[@control.Control] = [
    @control.Control::FollowParam(0, instrument=5),
    @control.Control::FollowParam(1, instrument=5),
    @control.Control::FollowParam(2, instrument=5),
    @control.Control::FollowParam(3, instrument=5),
  ]
  let sparse_schema = param_schema(sparse_local_slots)
  let dense_schema = param_schema(dense_keys)

  assert_eq(sparse_schema.follow_count, 4)
  assert_eq(dense_schema.follow_count, 4)
  assert_eq(schema_slot_count(sparse_schema), schema_slot_count(dense_schema))
  assert_true(sparse_schema.direct.length() <= DIRECT_PARAM_SLOT_CAP)
  assert_eq(sparse_schema.sparse_local_slots.length(), 2)
  assert_eq(dense_schema.sparse_local_slots.length(), 0)

  let base = score_controls.length()
  for i in 0..<4 {
    assert_eq(schema_slot_of(sparse_schema, sparse_local_slots[i]), base + i)
    assert_eq(schema_slot_of(dense_schema, dense_keys[i]), base + i)
  }

  fn build_image(keys : ReadOnlyArray[@control.Control]) -> FixedArray[Int32] {
    // 1 signal provider @ 1, 4 dynamic control ops @ 4, 14, 24, 34, route chain @ -44
    let w = FixedArray::make(64, 0)
    w[1] = 9
    let costs : ReadOnlyArray[Int32] = [2, 3, 5, 7]
    for i in 0..<4 {
      let op = 4 + i * 10
      w[op] = 25
      w[op + 1] = 2
      w[op + 2] = 1
      w[op + 5] = 1
      w[op + 6] = keys[i].encode()
      w[op + 7] = costs[i]
      let node = 44 + i * 4
      w[node] = if i < 3 { node + 4 } else { 0 }
      w[node + 1] = op
      w[node + 2] = 0
    }
    w
  }

  let w_sparse = build_image(sparse_local_slots)
  let w_dense = build_image(dense_keys)
  let f_sparse = follower()
  let f_dense = follower()
  plan_follows(
    f_sparse,
    Local(w_sparse),
    -44,
    sparse_local_slots,
    sparse_schema,
  )
  plan_follows(f_dense, Local(w_dense), -44, dense_keys, dense_schema)

  assert_eq(f_sparse.work, f_dense.work)
  assert_eq(route_work(w_sparse, -44, sparse_local_slots), f_sparse.work)
  assert_eq(route_work(w_dense, -44, dense_keys), f_dense.work)
  assert_eq(f_sparse.keys_lo, f_dense.keys_lo)
  assert_eq(f_sparse.keys_hi, f_dense.keys_hi)
  for i in 0..<4 {
    assert_true(follows(f_sparse, sparse_local_slots[i]))
    assert_true(follows(f_dense, dense_keys[i]))
  }
  // Unmentioned neighboring and wrong-instrument IDs are not followed.
  for
    absent in [
      @control.Control::FollowParam(39, instrument=5),
      @control.Control::FollowParam(42, instrument=5),
      @control.Control::FollowParam(sparse_id_beyond_cap - 1, instrument=5),
      @control.Control::FollowParam(sparse_id_beyond_cap + 1, instrument=5),
      @control.Control::FollowParam(40, instrument=6),
      @control.Control::FollowParam(
        @control.MAX_PARAM_INDICES - 1,
        instrument=6,
      ),
    ] {
    assert_false(follows(f_sparse, absent))
  }
}

///|
test "#803 phase 1: held Follower preserves its schema and bindings when control order changes" {
  let k0 = @control.Control::FollowParam(0, instrument=4)
  let k1 = @control.Control::FollowParam(1, instrument=4)
  let k2 = @control.Control::FollowParam(2, instrument=4)
  let order_abc : ReadOnlyArray[@control.Control] = [k0, k1, k2]
  let order_cab : ReadOnlyArray[@control.Control] = [k2, k0, k1]
  let schema_abc = param_schema(order_abc)
  let schema_cab = param_schema(order_cab)
  assert_true(schema_slot_of(schema_abc, k0) != schema_slot_of(schema_cab, k0))

  // Minimal image where only k0 and k2 are dynamic.
  let w = FixedArray::make(48, 0)
  w[1] = 9
  w[4] = 25
  w[5] = 2
  w[6] = 1
  w[9] = 1
  w[10] = k0.encode()
  w[11] = 3
  w[14] = 25
  w[15] = 2
  w[16] = 1
  w[19] = 1
  w[20] = k2.encode()
  w[21] = 5
  w[34] = 38
  w[35] = 4
  w[38] = 0
  w[39] = 14

  let held = follower()
  plan_follows(held, Local(w), -34, order_abc, schema_abc)
  let next = follower()
  plan_follows(next, Local(w), -34, order_cab, schema_cab)

  // Both followers resolve by their own captured schema with zero aliasing.
  assert_true(follows(held, k0))
  assert_false(follows(held, k1))
  assert_true(follows(held, k2))
  assert_true(follows(next, k0))
  assert_false(follows(next, k1))
  assert_true(follows(next, k2))
  assert_eq(held.work, next.work)
}
