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
    plan_follows(f, w, route, keys, Schema(keys))
    assert_eq(route_work(w, route, keys), f.work)
  }
  // Sanity: dynamic Gain contributes positive work; static-overridden Pan contributes 0.
  assert_true(route_work(w, route, [@control.Gain]) > 0)
  assert_eq(route_work(w, route, [@control.Pan]), 0)
}

///|
test "Schema and separated 3-word Follower mask support 128 follow params and sparse high IDs" {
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

  // Build 128 follow params (0..126 + sparse high ID) + 10 onset params
  let all_params : Array[@control.Control] = []
  for i in 0..<127 {
    all_params.push(@control.Control::FollowParam(i, instrument=2))
  }
  all_params.push(key_sparse)
  for i in 0..<10 {
    all_params.push(@control.Control::OnsetParam(i, instrument=2))
  }
  let ro_params = ReadOnlyArray::from_array(all_params)
  let schema = Schema(ro_params)
  assert_eq(schema.follow_count, 128)
  assert_eq(schema.length() - score_controls.length(), 138)
  assert_eq(schema.length(), score_controls.length() + 138)
  assert_true(schema.direct.length() <= DIRECT_PARAM_SLOT_CAP)

  // FollowParams packed densely at base ..< base + 128; OnsetParams at base + 128 ..< base + 138
  let slot_41 = schema.slot(key_41)
  let slot_sparse = schema.slot(key_sparse)
  assert_eq(slot_41, score_controls.length() + 41)
  assert_eq(slot_sparse, score_controls.length() + 127)
  assert_eq(schema.bit_of_slot(slot_41), FOLLOW_BIT_BASE + 41)
  assert_eq(schema.bit_of_slot(slot_sparse), FOLLOW_BIT_BASE + 127)
  assert_eq(
    schema.slot(@control.Control::OnsetParam(0, instrument=2)),
    score_controls.length() + 128,
  )

  let f = follower()
  plan_follows(f, w, route, ro_params, schema)
  assert_eq(route_work(w, route, ro_params), f.work)
  assert_true(f.work > 0)
  assert_true(follows(f, key_41))
  assert_true(follows(f, key_sparse))
  assert_true(
    has_mask_bit(
      f.builtin_keys,
      f.follow_lo,
      f.follow_hi,
      schema.bit_of_slot(slot_41),
    ),
  )
  assert_true(
    has_mask_bit(
      f.builtin_keys,
      f.follow_lo,
      f.follow_hi,
      schema.bit_of_slot(slot_sparse),
    ),
  )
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
  let sparse_schema = Schema(sparse_local_slots)
  let dense_schema = Schema(dense_keys)

  assert_eq(sparse_schema.follow_count, 4)
  assert_eq(dense_schema.follow_count, 4)
  assert_eq(sparse_schema.length(), dense_schema.length())
  assert_true(sparse_schema.direct.length() <= DIRECT_PARAM_SLOT_CAP)
  assert_eq(sparse_schema.sparse_local_slots.length(), 2)
  assert_eq(dense_schema.sparse_local_slots.length(), 0)

  let base = score_controls.length()
  for i in 0..<4 {
    assert_eq(sparse_schema.slot(sparse_local_slots[i]), base + i)
    assert_eq(dense_schema.slot(dense_keys[i]), base + i)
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
  plan_follows(f_sparse, w_sparse, -44, sparse_local_slots, sparse_schema)
  plan_follows(f_dense, w_dense, -44, dense_keys, dense_schema)

  assert_eq(f_sparse.work, f_dense.work)
  assert_eq(route_work(w_sparse, -44, sparse_local_slots), f_sparse.work)
  assert_eq(route_work(w_dense, -44, dense_keys), f_dense.work)
  assert_eq(f_sparse.builtin_keys, f_dense.builtin_keys)
  assert_eq(f_sparse.follow_lo, f_dense.follow_lo)
  assert_eq(f_sparse.follow_hi, f_dense.follow_hi)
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
  let schema_abc = Schema(order_abc)
  let schema_cab = Schema(order_cab)
  assert_true(schema_abc.slot(k0) != schema_cab.slot(k0))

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
  plan_follows(held, w, -34, order_abc, schema_abc)
  let next = follower()
  plan_follows(next, w, -34, order_cab, schema_cab)

  // Both followers resolve by their own captured schema with zero aliasing.
  assert_true(follows(held, k0))
  assert_false(follows(held, k1))
  assert_true(follows(held, k2))
  assert_true(follows(next, k0))
  assert_false(follows(next, k1))
  assert_true(follows(next, k2))
  assert_eq(held.work, next.work)
}

///|
test "#803 phase 3: single-pass route_work is O(R + K), excludes shadowed overrides, and keeps multiply" {
  // Route with 4 links:
  //   op_gain_dyn  @ 4:  Gain signal (cost 3)
  //   op_gain_stat @ 14: Gain static 0.5 (Multiply — does NOT shadow inner dynamic Gain)
  //   op_pan_dyn   @ 24: Pan signal (cost 5)
  //   op_pan_stat  @ 34: Pan static 0.25 (Override — shadows inner dynamic Pan)
  //   op_lpf_dyn   @ 44: LowpassCutoff signal (cost 4)
  //   route chain: -54 -> 58 -> 62 -> 66 -> 70 -> 0 (R = 5 links)
  let w = FixedArray::make(80, 0)
  w[1] = 9 // signal provider
  // op_gain_dyn @ 4
  w[4] = 25
  w[5] = 2
  w[6] = 1
  w[9] = 1
  w[10] = @control.Control::Gain.encode()
  w[11] = 3
  // op_gain_stat @ 14 (static 0.5)
  let half_bits = (0.5 : Double).reinterpret_as_int64()
  w[14] = 25
  w[15] = 1
  w[16] = 3
  w[19] = (half_bits & 0xffffffffL).to_int()
  w[20] = (half_bits >> 32).to_int()
  w[21] = @control.Control::Gain.encode()
  // op_pan_dyn @ 24
  w[24] = 25
  w[25] = 2
  w[26] = 1
  w[29] = 1
  w[30] = @control.Control::Pan.encode()
  w[31] = 5
  // op_pan_stat @ 34 (static Override)
  w[34] = 25
  w[35] = 1
  w[36] = 3
  w[41] = @control.Control::Pan.encode()
  // op_lpf_dyn @ 44
  w[44] = 25
  w[45] = 2
  w[46] = 1
  w[49] = 1
  w[50] = @control.Control::LowpassCutoff.encode()
  w[51] = 4
  // route chain
  w[54] = 58
  w[55] = 4
  w[58] = 62
  w[59] = 14
  w[62] = 66
  w[63] = 24
  w[66] = 70
  w[67] = 34
  w[70] = 0
  w[71] = 44

  let keys : ReadOnlyArray[@control.Control] = [
    @control.Gain,
    @control.Pan,
    @control.LowpassCutoff,
  ]
  let f = follower()
  plan_follows(f, w, -54, keys, Schema(keys))
  assert_true(follows(f, @control.Gain))
  assert_false(follows(f, @control.Pan))
  assert_true(follows(f, @control.LowpassCutoff))
  // Single-pass cost: 5 route links + 3 (Gain provider) + 4 (LPF provider) = 12
  // (old O(K * R) would have been 5*2 + 3 + 4 = 17).
  assert_eq(f.work, 12)
  assert_eq(route_work(w, -54, keys), 12)
}

///|
test "#803 phase 3: Controls::read_follow O(K) ctz clear isolates reused buffer across voices" {
  let k0 = @control.Control::FollowParam(0, instrument=3)
  let k1 = @control.Control::FollowParam(65, instrument=3)
  let schema = Schema([k0, k1])
  let s0 = schema.slot(k0)
  let s1 = schema.slot(k1)
  assert_true(s0 >= 23 && s0 < 64)
  assert_true(s1 >= 23)

  // Pre-seed the backing buffer with stale sentinel values in every slot.
  let frame = Controls()
  frame.values.fill(@control.ControlValue(999.0))
  let w = FixedArray::make(32, 0)
  // Static-only route with no ops: route = 0, manually mark only k0 active to
  // verify ctz clears only bit s0 while Controls::get masks out stale k1.
  let f = follower()
  f.image = w
  f.route = 0
  f.schema = schema
  f.builtin_keys = 0UL
  f.follow_lo = 1UL << 0
  f.follow_hi = 0UL
  let bus = bus_reader()
  assert_true(frame.read_follow(f, bus, 0L))
  assert_true(frame[k0].is_absent())
  // Stale backing slot is untouched (O(K) clear), yet Controls::get hides it!
  assert_eq(frame.values[s1].get(), Some(999.0))
  assert_true(frame[k1].is_absent())
}

///|
test "Controls supports Double assignment, Schema indexing, iter2, Default, Show, and ControlValue Mul" {
  let c : Controls = Default::default()
  c[Gain] = 0.5
  c[Pan] = -0.25
  assert_eq(c[Gain].get(), Some(0.5))
  assert_eq(c[Pan].get(), Some(-0.25))
  inspect(c, content="{gain: 0.5, pan: -0.25}")

  let collected : Array[String] = []
  for key, value in c {
    collected.push("\{key.name()}=\{value}")
  }
  assert_eq(collected, ["gain=0.5", "pan=-0.25"])

  let s : Schema = Default::default()
  assert_eq(s[Gain], @control.Control::Gain.encode())
  let product = @control.ControlValue(0.5) * @control.ControlValue(0.4)
  assert_eq(product.get(), Some(0.2))
}

///|
test "#829: static Override shadows only its own bit in follow_lo and follow_hi" {
  // Declare 128 follow params so id 1/63 live in follow_lo and id 64/127 live in follow_hi.
  let params : Array[@control.Control] = []
  for i in 0..<128 {
    params.push(@control.Control::FollowParam(i, instrument=7))
  }
  let ro_params = ReadOnlyArray::from_array(params)
  let schema = Schema(ro_params)
  let k_lo_shadow = ro_params[1]
  let k_lo_keep = ro_params[63]
  let k_hi_shadow = ro_params[64]
  let k_hi_keep = ro_params[127]

  // Build route scanned inside-out:
  //   4 dynamic ops (k_lo_shadow, k_lo_keep, k_hi_shadow, k_hi_keep)
  //   followed by 2 static Override ops (k_lo_shadow, k_hi_shadow)
  let w = FixedArray::make(128, 0)
  w[1] = 9 // signal provider
  let dyn_keys : ReadOnlyArray[@control.Control] = [
    k_lo_shadow, k_lo_keep, k_hi_shadow, k_hi_keep,
  ]
  for i in 0..<4 {
    let op = 4 + i * 10
    w[op] = 25 // TAG_CONTROL
    w[op + 1] = 2 // has_provider
    w[op + 2] = 1 // provider count
    w[op + 5] = 1 // provider @ 1
    w[op + 6] = dyn_keys[i].encode()
    w[op + 7] = 1 // cost
  }
  let static_keys : ReadOnlyArray[@control.Control] = [k_lo_shadow, k_hi_shadow]
  for i in 0..<2 {
    let op = 44 + i * 10
    w[op] = 25 // TAG_CONTROL
    w[op + 1] = 1 // 1-edge fixed scalar (no provider)
    w[op + 2] = 3 // 2-word Double value + 1-word key
    w[op + CONTROL_FIXED_KEYS] = static_keys[i].encode()
  }
  // Route links @ 70, 74, 78, 82, 86, 90
  let ops : ReadOnlyArray[Int32] = [4, 14, 24, 34, 44, 54]
  for i in 0..<6 {
    let node = 70 + i * 4
    w[node] = if i < 5 { node + 4 } else { 0 }
    w[node + 1] = ops[i]
    w[node + 2] = 0
  }

  let f = follower()
  plan_follows(f, w, -70, ro_params, schema)
  assert_false(follows(f, k_lo_shadow))
  assert_true(follows(f, k_lo_keep))
  assert_false(follows(f, k_hi_shadow))
  assert_true(follows(f, k_hi_keep))
  assert_eq(f.builtin_keys, 0UL)
  assert_eq(f.follow_lo, 1UL << 63)
  assert_eq(f.follow_hi, 1UL << 63)
}
