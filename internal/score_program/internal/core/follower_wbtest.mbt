///|
test "route_work and plan_follows agree across dynamic, static, duplicate, and non-following keys" {
  // Minimal score image with three linked route entries:
  //   signal_node @ 1: tag=9 (non-scalar signal, != 7)
  //   scalar_node @ 2: tag=7 (scalar, non-dynamic)
  //   op_gain     @ 4:  tag=25, arity=2, signal=1, key=Gain,   cost=3
  //   op_pan      @ 14: tag=25, arity=2, signal=1, key=Pan,    cost=5
  //   op_static   @ 24: tag=25, arity=2, signal=2, key=Pan,    cost=2 (static override)
  //   route chain @ -34 -> 38 -> 42 -> 0
  let w = FixedArray::make(48, 0)
  w[1] = 9
  w[2] = 7
  // op_gain @ 4
  w[4] = 25
  w[5] = 2
  w[6] = 1
  w[9] = 1
  w[10] = @control.Gain.encode()
  w[11] = 3
  // op_pan @ 14
  w[14] = 25
  w[15] = 2
  w[16] = 1
  w[19] = 1
  w[20] = @control.Pan.encode()
  w[21] = 5
  // op_static @ 24 (static Pan override resets dynamic=false)
  w[24] = 25
  w[25] = 2
  w[26] = 1
  w[29] = 2
  w[30] = @control.Pan.encode()
  w[31] = 2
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
  let all = [ for k in @control.Control::all() => k ]
  let key_sets : Array[Array[@control.Control]] = [
    [],
    [@control.Gain],
    [@control.Pan],
    [@control.Gain, @control.Pan],
    [@control.Gain, @control.Gain, @control.Pan, @control.Pan],
    all,
  ]
  for keys in key_sets {
    let fixed = FixedArray::from_array(keys[:])
    let ro = ReadOnlyArray::from_array(keys[:])
    let f = follower()
    plan_follows(f, Local(w), route, fixed)
    assert_eq(route_work(w, route, ro), f.work)
  }
  // Sanity: dynamic Gain contributes positive work; static-overridden Pan contributes 0.
  assert_true(route_work(w, route, [@control.Gain]) > 0)
  assert_eq(route_work(w, route, [@control.Pan]), 0)
}
