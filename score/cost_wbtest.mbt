///|
fn cost_tuple(c : @pattern.QueryCost) -> (Double, Double, Int32, Double) {
  (c.events, c.work, c.depth, c.magnitude)
}

///|
test "PatternExpr::query_cost and cost_shares satisfy algebraic bounds across combinators" {
  let bd = vm_play("bd")
  let sd = vm_play("sd", pitch=64.0)
  let hh = vm_play("hh", pitch=72.0)
  let chord = PatternExpr(
    Chord(vm_test_sound("ping"), ReadOnlyArray::from_array([60, 64, 67])),
  )
  let silence = PatternExpr(Combine(Silence))

  let sil_cost = silence.query_cost(1.0)
  assert_eq(sil_cost.events, 0.0)
  assert_eq(sil_cost.work, 2.0)

  let bd_cost = bd.query_cost(1.0)
  assert_true(bd_cost.events >= 1.0)
  assert_true(bd_cost.work > 0.0)

  let chord_cost = chord.query_cost(1.0)
  assert_eq(chord_cost.events, bd_cost.events * 3.0)

  let seq = vm_seq([bd, sd, silence, hh])
  let seq_cost = seq.query_cost(1.0)
  assert_true(seq_cost.events >= 3.0)

  let fast_e = PatternExpr(Combine(Fast(bd, vm_ts(2L, 1L))))
  assert_eq(fast_e.query_cost(1.0).events, bd.query_cost(2.0).events)
  let slow_e = PatternExpr(Combine(Slow(bd, vm_ts(2L, 1L))))
  assert_eq(slow_e.query_cost(2.0).events, bd.query_cost(1.0).events)

  let ply_e = PatternExpr(Combine(Ply(bd, @pattern.PlyCount(3))))
  assert_eq(ply_e.query_cost(1.0).events, bd.query_cost(1.0).events * 3.0)

  let stacked = vm_stack([bd, chord])
  assert_eq(stacked.query_cost(1.0).events, bd_cost.events + chord_cost.events)
  let shares = stacked.cost_shares(@pattern.QueryCostMetric::Events, 1.0)
  assert_eq(shares.length(), 2)
  assert_eq(shares[0].1, bd_cost.events)
  assert_eq(shares[1].1, chord_cost.events)

  let ref_id = @identity.PatternNodeId::from_string("cost_ref_a")
  let ref_a = PatternExpr(Reference(ref_id, chord, label=Some("a")))
  let mix = vm_stack([ref_a, bd])
  let ref_shares = mix.cost_shares(@pattern.QueryCostMetric::Events, 1.0)
  assert_eq(ref_shares.length(), 2)
  assert_true(
    ref_shares[0].0 is @pattern.CostCulprit::Reference(_, label=Some("a")),
  )
}

///|
test "PatternExpr::query_cost and cost_shares fold single-element Stack in expr, voices, and controls" {
  let bd = vm_play("bd")
  let ref_id = @identity.PatternNodeId::from_string("single_stack_ref")
  let wrapped_expr = PatternExpr(Combine(Stack([bd])))
  let ref_node = PatternExpr(Reference(ref_id, bd, label=Some("a")))
  let wrapped_ref = PatternExpr(Combine(Stack([ref_node])))
  let plain_voice = PatternExpr(Instruments(bd, Leaf(@sound.default_sound)))
  let wrapped_voice = PatternExpr(
    Instruments(bd, Combine(Stack([Leaf(@sound.default_sound)]))),
  )
  let sine_leaf : PatternTree[ControlInput] = Leaf(
    Signal(Sine, low=200.0, high=900.0, rate=@pattern.TimeScale::unit()),
  )
  let plain_ctrl = PatternExpr(ModulateControl(bd, sine_leaf, Common(Gain)))
  let wrapped_ctrl = PatternExpr(
    ModulateControl(bd, Combine(Stack([sine_leaf])), Common(Gain)),
  )
  for width in [0.0, 0.125, 1.0] {
    assert_eq(
      cost_tuple(wrapped_expr.query_cost(width)),
      cost_tuple(bd.query_cost(width)),
    )
    assert_eq(
      cost_tuple(wrapped_ref.query_cost(width)),
      cost_tuple(ref_node.query_cost(width)),
    )
    assert_eq(
      cost_tuple(wrapped_voice.query_cost(width)),
      cost_tuple(plain_voice.query_cost(width)),
    )
    assert_eq(
      cost_tuple(wrapped_ctrl.query_cost(width)),
      cost_tuple(plain_ctrl.query_cost(width)),
    )
  }
}

///|
test "query_cost and cost_shares handle deep anonymous chains iteratively" {
  let mut deep = vm_play("bd")
  for _ in 0..<1500 {
    deep = PatternExpr(Combine(Reverse(deep)))
  }
  let stacked = PatternExpr(Combine(Stack([deep, vm_play("sd")])))
  let cost = stacked.query_cost(1.0)
  assert_true(cost.depth > 1500)
  let shares = stacked.cost_shares(Depth, 1.0)
  assert_eq(shares.length(), 1)
  assert_true(shares[0].1 > 1500.0)
}
