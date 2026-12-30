///|
fn cost_tuple(c : QueryCost) -> (Double, Double, Int32, Double) {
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
  // Three times as many in the cycle, and still two that its ends may cut.
  assert_eq(ply_e.query_cost(1.0).events, 3.0 + 2.0)

  let stacked = vm_stack([bd, chord])
  assert_eq(stacked.query_cost(1.0).events, bd_cost.events + chord_cost.events)
  let shares = stacked.cost_shares(QueryCostMetric::Events, 1.0)
  assert_eq(shares.length(), 2)
  assert_eq(shares[0].1, bd_cost.events)
  assert_eq(shares[1].1, chord_cost.events)

  let ref_id = @identity.PatternNodeId::from_string("cost_ref_a")
  let ref_a = PatternExpr(Reference(ref_id, chord, label=Some("a")))
  let mix = vm_stack([ref_a, bd])
  let ref_shares = mix.cost_shares(QueryCostMetric::Events, 1.0)
  assert_eq(ref_shares.length(), 2)
  assert_true(ref_shares[0].0 is CostCulprit::Reference(_, label=Some("a")))
}

///|
test "PatternExpr::query_cost and cost_shares fold single-element Stack in expr, voices, and controls" {
  let bd = vm_play("bd")
  let ref_id = @identity.PatternNodeId::from_string("single_stack_ref")
  let wrapped_expr = PatternExpr(Combine(Stack([bd])))
  let ref_node = PatternExpr(Reference(ref_id, bd, label=Some("a")))
  let wrapped_ref = PatternExpr(Combine(Stack([ref_node])))
  let plain_voice = PatternExpr(Instruments(bd, Leaf(@palette.default_sound)))
  let wrapped_voice = PatternExpr(
    Instruments(bd, Combine(Stack([Leaf(@palette.default_sound)]))),
  )
  let sine_leaf : PatternTree[ControlInput] = Leaf(
    Signal(Sine, low=200.0, high=900.0, rate=@pattern.TimeScale::unit()),
  )
  let plain_ctrl = PatternExpr(Control(bd, Common(Gain), sine_leaf))
  let wrapped_ctrl = PatternExpr(
    Control(bd, Common(Gain), Combine(Stack([sine_leaf]))),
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

///|
test "cost_shares distinguishes base and changed branches in Every and Jux" {
  let bd = vm_play("bd")
  let ref_a = PatternExpr(
    Reference(
      @identity.PatternNodeId::from_string("branch_a"),
      bd,
      label=Some("a"),
    ),
  )
  let ref_b = PatternExpr(
    Reference(
      @identity.PatternNodeId::from_string("branch_b"),
      bd,
      label=Some("b"),
    ),
  )
  // Both branches carry a control bus so `shift_changed` is true and the
  // changed branch carries extra shift/layer cost compared to the base branch.
  let base = PatternExpr(Control(ref_a, Common(Gain), Leaf(Value(0.5))))
  let changed = PatternExpr(Control(ref_b, Common(Pan), Leaf(Value(0.25))))

  let every_expr = PatternExpr(
    Combine(Every(base, changed, @time.CycleCount(2))),
  )
  let every_depth = every_expr.cost_shares(Depth, 1.0)
  assert_eq(every_depth.length(), 2)
  assert_true(every_depth[0].0 is CostCulprit::Reference(_, label=Some("a")))
  assert_true(every_depth[1].0 is CostCulprit::Reference(_, label=Some("b")))
  assert_true(every_depth[1].1 > every_depth[0].1)

  let every_work = every_expr.cost_shares(Work, 1.0)
  assert_eq(every_work.length(), 2)
  assert_true(every_work[0].0 is CostCulprit::Reference(_, label=Some("a")))
  assert_true(every_work[1].0 is CostCulprit::Reference(_, label=Some("b")))
  assert_true(every_work[1].1 > every_work[0].1)

  let jux_expr = PatternExpr(Jux(base, changed))
  let jux_work = jux_expr.cost_shares(Work, 1.0)
  assert_eq(jux_work.length(), 2)
  assert_true(jux_work[0].0 is CostCulprit::Reference(_, label=Some("a")))
  assert_true(jux_work[1].0 is CostCulprit::Reference(_, label=Some("b")))
  assert_true(jux_work[1].1 > jux_work[0].1)

  let jux_depth = jux_expr.cost_shares(Depth, 1.0)
  assert_eq(jux_depth.length(), 1)
  assert_true(jux_depth[0].0 is CostCulprit::Reference(_, label=Some("b")))
}

///|
test "cost_shares does not reuse delegated share_memo inside Fast" {
  let bd = vm_play("bd")
  let ref_x = PatternExpr(
    Reference(@identity.PatternNodeId::from_string("x"), bd, label=Some("x")),
  )
  let ref_y = PatternExpr(
    Reference(@identity.PatternNodeId::from_string("y"), bd, label=Some("y")),
  )
  let inner_stack = vm_stack([ref_x, ref_y])
  let ref_a = PatternExpr(
    Reference(
      @identity.PatternNodeId::from_string("a"),
      inner_stack,
      label=Some("a"),
    ),
  )
  let fast_a = PatternExpr(
    Combine(Fast(ref_a, @pattern.TimeScale(@time.Rational::from_int(4)))),
  )
  // First branch evaluates `ref_a` with delegate=true (delegating to x and y).
  // Second branch evaluates the same `ref_a` under `Fast(4)` with
  // delegate=false, which must attribute directly to `a` rather than reusing
  // the cached delegate=true entry.
  let mix = vm_stack([ref_a, fast_a])
  let shares = mix.cost_shares(Events, 1.0)
  assert_eq(shares.length(), 3)
  let mut has_x = false
  let mut has_y = false
  let mut a_events = 0.0
  for item in shares {
    match item.0 {
      CostCulprit::Reference(_, label=Some("x")) => has_x = true
      CostCulprit::Reference(_, label=Some("y")) => has_y = true
      CostCulprit::Reference(_, label=Some("a")) => a_events = item.1
      _ => ()
    }
  }
  assert_true(has_x)
  assert_true(has_y)
  // Two voices at 4x speed over 1 cycle -> 8 events attributed to `a`.
  assert_true(a_events >= 8.0)
}

///|
test "cost_shares walks a shared pattern once per delegate mode, also inside Fast" {
  let mut expr = PatternExpr(
    Reference(
      @identity.PatternNodeId::from_string("shared"),
      vm_play("bd"),
      label=Some("shared"),
    ),
  )
  // 2^40 ways to the reference, but only 41 widths.
  for _ in 0..<40 {
    expr = PatternExpr(
      Combine(
        Every(
          expr,
          PatternExpr(Combine(Fast(expr, vm_ts(2L, 1L)))),
          @time.CycleCount(2),
        ),
      ),
    )
  }
  let shares = expr.cost_shares(Work, 0.125)
  assert_eq(shares.length(), 1)
  assert_true(shares[0].0 is Reference(_, label=Some("shared")))
}

///|
test "cost_shares handles 24 distinct Fast factors inside Every in linear time" {
  let primes : ReadOnlyArray[Int64] = [
    2L, 3L, 5L, 7L, 11L, 13L, 17L, 19L, 23L, 29L, 31L, 37L, 41L, 43L, 47L, 53L, 59L,
    61L, 67L, 71L, 73L, 79L, 83L, 89L,
  ]
  let mut expr = PatternExpr(
    Reference(
      @identity.PatternNodeId::from_string("shared_primes"),
      vm_play("bd"),
      label=Some("shared_primes"),
    ),
  )
  for p in primes {
    expr = PatternExpr(
      Combine(
        Every(
          expr,
          PatternExpr(Combine(Fast(expr, vm_ts(p, 1L)))),
          @time.CycleCount(2),
        ),
      ),
    )
  }
  let width = 2.0 / 45.0
  let shares = expr.cost_shares(Work, width)
  assert_eq(shares.length(), 1)
  assert_true(shares[0].0 is Reference(_, label=Some("shared_primes")))
}

///|
test "cost_shares avoids quadratic expansion on shared Stack inside Sequence" {
  let n = 512
  let x = vm_play("bd")
  let layer = PatternExpr(Combine(Stack(ReadOnlyArray::makei(n, _ => x))))
  let expr = PatternExpr(Combine(Sequence(ReadOnlyArray::makei(n, _ => layer))))
  let shares = expr.cost_shares(Events, 2.0 / 45.0)
  assert_eq(shares.length(), n)
}

///|
test "a reference without a name hands on the shares of what is in it" {
  let node = @identity.PatternNodeId::from_string
  let named = PatternExpr(Reference(node("a"), vm_play("bd"), label=Some("a")))
  let effect = PatternExpr(Reference(node("after:echo"), named, label=None))
  for metric in [QueryCostMetric::Events, Work, Depth] {
    guard effect.cost_shares(metric, 1.0) is [(culprit, spent)] else {
      fail("expected one share")
    }
    assert_true(culprit is Reference(_, label=Some("a")))
    let whole = effect.query_cost(1.0)
    let expected = match metric {
      Events => whole.events
      Work => whole.work
      _ => whole.depth.to_double()
    }
    assert_eq(spent, expected)
  }
}

///|
test "costs that share a table are those of each expression alone" {
  let bd = vm_play("bd")
  let fast = PatternExpr(Combine(Fast(bd, vm_ts(3L, 1L))))
  let both = vm_stack([bd, fast])
  let costs = QueryCosts()
  for expr in [fast, both, bd, both] {
    assert_eq(cost_tuple(costs.of(expr, 0.5)), cost_tuple(expr.query_cost(0.5)))
  }
}

///|
test "CostShares: one culprit in both branches of a choice spends the larger, in layers the sum" {
  let culprit = CostCulprit::Reference(
    @identity.PatternNodeId::from_string("both"),
    label=None,
  )
  let small = CostShares::single(culprit, NodeCost::pure())
  let large = CostShares::single(culprit, NodeCost::pure() + NodeCost::pure())
  let events = (shares : CostShares) => {
    guard shares.entries is [(_, cost)] else { fail("a culprit has one entry") }
    cost.events.anywhere
  }
  inspect(events(small), content="2")
  inspect(events(large), content="4")
  inspect(events(small.max_of(large)), content="4")
  inspect(events(large.max_of(small)), content="4")
  inspect(
    events(CostShares::merge([..small.entries, ..large.entries])),
    content="6",
  )
}
