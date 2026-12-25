///|
fn assert_entry_period_parity(expr : PatternExpr) -> Unit raise {
  let expected = expr.to_snapshot().pat().entry_period()
  let actual = expr.entry_period()
  assert_eq(actual, expected)
}

///|
fn assert_repeat_parity(expr : PatternExpr) -> Unit raise {
  let expected = expr.to_snapshot().repeat()
  let actual = expr.repeat()
  assert_eq(actual, expected)
}

///|
test "PatternExpr::entry_period parity across structural combinators" {
  let bd = PatternExpr(Play(@sound.Note(@sound.default_sound)))
  let sd = PatternExpr(Play(@sound.Note(@sound.default_sound, pitch=64.0)))
  let silent = PatternExpr(Combine(Silence))
  let two = @pattern.TimeScale(@time.Rational::from_int(2))
  let three_halves = @pattern.TimeScale(@time.Rational(3L, 2L))
  let four = @time.CycleCount(4)
  let loop_span = @time.CycleLoop(1, cycles=@time.CycleCount(3))
  let prob = @pattern.Probability(0.5)
  let scramble = @pattern.Scramble(4, probability=prob, seed=7)
  let id_scramble = @pattern.Scramble(
    4,
    probability=@pattern.Probability(0.0),
    seed=7,
  )
  let rhythm = @rhythm.Rhythm::euclid(pulses=3, steps=8)
  let silent_rhythm = @rhythm.Rhythm::euclid(pulses=0, steps=8)
  let ply2 = @pattern.PlyCount(2)
  let ref_id = @identity.PatternNodeId::from_string("ref_a")

  let slow_bd = PatternExpr(Combine(Slow(bd, two)))
  let fast_sd = PatternExpr(Combine(Fast(sd, three_halves)))
  let weighted = @pattern.WeightedSlots([(slow_bd, 2), (fast_sd, 3)])

  let cases : Array[PatternExpr] = [
    bd,
    PatternExpr(Chord(@sound.default_sound, [60, 64, 67])),
    PatternExpr(Combine(Sequence([slow_bd, fast_sd]))),
    PatternExpr(Combine(Stack([slow_bd, fast_sd]))),
    PatternExpr(Combine(Stack([silent, fast_sd]))),
    PatternExpr(Combine(Weighted(weighted))),
    PatternExpr(Combine(Reverse(fast_sd))),
    PatternExpr(Combine(Fast(slow_bd, three_halves))),
    PatternExpr(Combine(Slow(fast_sd, two))),
    PatternExpr(Combine(Iter(fast_sd, four))),
    PatternExpr(Combine(LoopCycle(slow_bd, loop_span))),
    PatternExpr(Combine(Scramble(fast_sd, scramble))),
    PatternExpr(Combine(Scramble(fast_sd, id_scramble))),
    PatternExpr(Combine(Ply(slow_bd, ply2))),
    PatternExpr(Combine(Euclid(fast_sd, rhythm))),
    PatternExpr(Combine(Euclid(slow_bd, silent_rhythm))),
    PatternExpr(Combine(Degrade(slow_bd, prob, None))),
    PatternExpr(Combine(Every(slow_bd, fast_sd, four))),
    PatternExpr(Reference(ref_id, slow_bd, label=Some("a"))),
    PatternExpr(Jux(slow_bd, fast_sd)),
    PatternExpr(Instruments(slow_bd, Leaf(@sound.default_sound))),
    PatternExpr(SetControl(slow_bd, Common(Gain), 0.5)),
    PatternExpr(
      ModulateControl(
        slow_bd,
        Combine(Slow(Leaf(Value(0.8)), two)),
        Common(Gain),
      ),
    ),
    PatternExpr(
      Slice(
        slow_bd,
        Combine(Slow(Combine(Sequence([Leaf(0), Leaf(1)])), two)),
        4,
      ),
    ),
    PatternExpr(Slice(silent, Combine(Slow(Leaf(0), two)), 4)),
    PatternExpr(Slice(slow_bd, Combine(Silence), 4)),
  ]
  for expr in cases {
    assert_entry_period_parity(expr)
  }

  // Silence is the identity element of PeriodKind, so time transforms on pure
  // silence always stay unit-periodic (`Some(1)`).
  let fast_silent = PatternExpr(Combine(Fast(silent, two)))
  assert_eq(fast_silent.entry_period(), Some(@pattern.Period::one()))
  assert_eq(
    PatternExpr(Combine(Reverse(fast_silent))).entry_period(),
    Some(@pattern.Period::one()),
  )
  assert_eq(
    PatternExpr(Combine(Iter(fast_silent, four))).entry_period(),
    Some(@pattern.Period::one()),
  )
  assert_eq(
    PatternExpr(Combine(LoopCycle(fast_silent, loop_span))).entry_period(),
    Some(@pattern.Period::one()),
  )
  assert_eq(
    PatternExpr(Combine(Every(fast_silent, silent, four))).entry_period(),
    Some(@pattern.Period::one()),
  )
}

///|
test "PatternExpr::repeat parity across combinators and signals" {
  let bd = PatternExpr(Play(@sound.Note(@sound.default_sound)))
  let sd = PatternExpr(Play(@sound.Note(@sound.default_sound, pitch=64.0)))
  let silent = PatternExpr(Combine(Silence))
  let two = @pattern.TimeScale(@time.Rational::from_int(2))
  let three_halves = @pattern.TimeScale(@time.Rational(3L, 2L))
  let four = @time.CycleCount(4)
  let loop_span = @time.CycleLoop(1, cycles=@time.CycleCount(3))
  let prob = @pattern.Probability(0.5)
  let scramble = @pattern.Scramble(4, probability=prob, seed=7)
  let id_scramble = @pattern.Scramble(
    4,
    probability=@pattern.Probability(0.0),
    seed=7,
  )
  let rhythm = @rhythm.Rhythm::euclid(pulses=3, steps=8)
  let ply2 = @pattern.PlyCount(2)
  let ref_id = @identity.PatternNodeId::from_string("ref_r")

  let slow_bd = PatternExpr(Combine(Slow(bd, two)))
  let fast_sd = PatternExpr(Combine(Fast(sd, three_halves)))
  let weighted = @pattern.WeightedSlots([(slow_bd, 2), (fast_sd, 3)])
  let ramp_signal : PatternTree[ControlInput] = Leaf(
    Signal(Ramp, rate=two, low=0.0, high=1.0),
  )
  let sine_signal : PatternTree[ControlInput] = Leaf(
    Signal(Sine, rate=three_halves, low=0.0, high=1.0),
  )

  let cases : Array[PatternExpr] = [
    bd,
    PatternExpr(Chord(@sound.default_sound, [60, 64, 67])),
    PatternExpr(Combine(Sequence([slow_bd, fast_sd]))),
    PatternExpr(Combine(Stack([slow_bd, fast_sd]))),
    PatternExpr(Combine(Stack([silent, fast_sd]))),
    PatternExpr(Combine(Weighted(weighted))),
    PatternExpr(Combine(Reverse(fast_sd))),
    PatternExpr(Combine(Fast(slow_bd, three_halves))),
    PatternExpr(Combine(Slow(fast_sd, two))),
    PatternExpr(Combine(Iter(fast_sd, four))),
    PatternExpr(Combine(LoopCycle(slow_bd, loop_span))),
    PatternExpr(Combine(Scramble(fast_sd, scramble))),
    PatternExpr(Combine(Scramble(fast_sd, id_scramble))),
    PatternExpr(Combine(Ply(slow_bd, ply2))),
    PatternExpr(Combine(Euclid(fast_sd, rhythm))),
    PatternExpr(Combine(Degrade(slow_bd, prob, None))),
    PatternExpr(Combine(Every(slow_bd, fast_sd, four))),
    PatternExpr(Reference(ref_id, slow_bd, label=Some("a"))),
    PatternExpr(Jux(slow_bd, fast_sd)),
    PatternExpr(Instruments(slow_bd, Leaf(@sound.default_sound))),
    PatternExpr(SetControl(slow_bd, Common(Gain), 0.5)),
    PatternExpr(ModulateControl(slow_bd, ramp_signal, Common(Gain))),
    PatternExpr(ModulateControl(slow_bd, sine_signal, Common(Gain))),
    PatternExpr(
      Slice(
        slow_bd,
        Combine(Slow(Combine(Sequence([Leaf(0), Leaf(1)])), two)),
        4,
      ),
    ),
  ]
  for expr in cases {
    assert_repeat_parity(expr)
  }
  assert_eq(silent.repeat(), @pattern.Repeat::steady())
}

///|
test "PatternExpr::entry_period and repeat handle shared DAG without exponential blowup" {
  let mut node = PatternExpr(Play(@sound.Note(@sound.default_sound)))
  let ref_id = @identity.PatternNodeId::from_string("dag_node")
  for _ in 0..<24 {
    node = PatternExpr(
      Combine(
        Stack([
          PatternExpr(Reference(ref_id, node, label=None)),
          PatternExpr(Reference(ref_id, node, label=None)),
        ]),
      ),
    )
  }
  assert_eq(node.entry_period(), Some(@pattern.Period::one()))
  assert_eq(node.repeat(), @pattern.Repeat::every(@pattern.Period::one()))
}

///|
test "PatternExpr::repeat preserves exact periods past MAX_PERIOD" {
  let bd = PatternExpr(Play(@sound.Note(@sound.default_sound)))
  let slow_2000 = PatternExpr(
    Combine(Slow(bd, @pattern.TimeScale(@time.Rational::from_int(2000)))),
  )
  assert_repeat_parity(slow_2000)
  assert_eq(
    slow_2000.repeat(),
    @pattern.Repeat::every(@pattern.Period(@time.Rational::from_int(2000))),
  )
  let layers = [61, 59, 53, 47, 43, 41, 37, 31, 29, 23, 19, 25].map(n => {
    PatternExpr(
      Combine(
        Every(
          bd,
          PatternExpr(
            Combine(Fast(bd, @pattern.TimeScale(@time.Rational::from_int(2)))),
          ),
          @time.CycleCount(n),
        ),
      ),
    )
  })
  let stacked = PatternExpr(Combine(Stack(ReadOnlyArray::from_array(layers))))
  assert_repeat_parity(stacked)
}

///|
fn assert_can_loop_parity(expr : PatternExpr) -> Unit raise {
  let doc_can_loop = expr.to_snapshot().can_loop()
  assert_eq(expr.can_loop(), doc_can_loop)
}

///|
test "PatternExpr::can_loop matches PatternSnapshot::can_loop including MAX_PERIOD boundary" {
  let bd = PatternExpr(Play(@sound.Note(@sound.default_sound)))
  let slow_33 = PatternExpr(
    Combine(Slow(bd, @pattern.TimeScale(@time.Rational::from_int(33)))),
  )
  let slow_37 = PatternExpr(
    Combine(Slow(bd, @pattern.TimeScale(@time.Rational::from_int(37)))),
  )
  let slow_1024 = PatternExpr(
    Combine(Slow(bd, @pattern.TimeScale(@time.Rational::from_int(1024)))),
  )
  let slow_1025 = PatternExpr(
    Combine(Slow(bd, @pattern.TimeScale(@time.Rational::from_int(1025)))),
  )
  let ok_stack = PatternExpr(Combine(Stack([slow_33, slow_1024])))
  let over_stack = PatternExpr(Combine(Stack([slow_33, slow_1025])))
  let coprime_stack = PatternExpr(Combine(Stack([slow_33, slow_37])))
  let controlled_coprime = PatternExpr(
    SetControl(coprime_stack, Common(Gain), 0.5),
  )
  let jux_over = PatternExpr(Jux(slow_33, slow_1025))
  let jux_ok = PatternExpr(Jux(slow_33, slow_1024))
  assert_true(ok_stack.can_loop())
  assert_false(over_stack.can_loop())
  assert_true(coprime_stack.can_loop())
  for
    expr in [
      slow_1024, slow_1025, ok_stack, over_stack, coprime_stack, controlled_coprime,
      jux_over, jux_ok,
    ] {
    assert_can_loop_parity(expr)
  }
}

///|
test "PatternExpr::can_loop memoizes shared Stack DAGs without exponential blowup" {
  let bd = PatternExpr(Play(@sound.Note(@sound.default_sound)))
  let mut node = bd
  for _ in 0..<24 {
    node = PatternExpr(Combine(Stack([node, node])))
  }
  assert_true(node.can_loop())
}

///|
test "PatternExpr::can_loop applies transforms per Stack layer and matches silent sequence rules" {
  let bd = PatternExpr(Play(@sound.Note(@sound.default_sound)))
  let silent = PatternExpr(Combine(Silence))
  let slow_33 = PatternExpr(
    Combine(Slow(bd, @pattern.TimeScale(@time.Rational::from_int(33)))),
  )
  let slow_37 = PatternExpr(
    Combine(Slow(bd, @pattern.TimeScale(@time.Rational::from_int(37)))),
  )
  let coprime = PatternExpr(Combine(Stack([slow_33, slow_37])))
  assert_true(PatternExpr(Combine(Reverse(coprime))).can_loop())
  assert_true(
    PatternExpr(
      Combine(Slow(coprime, @pattern.TimeScale(@time.Rational::from_int(2)))),
    ).can_loop(),
  )
  assert_true(
    PatternExpr(Combine(Iter(coprime, @time.CycleCount(4)))).can_loop(),
  )
  let silent_seq = PatternExpr(Combine(Sequence([silent, silent])))
  let slow_silent_seq = PatternExpr(
    Combine(
      Slow(silent_seq, @pattern.TimeScale(@time.Rational::from_int(1025))),
    ),
  )
  assert_false(PatternExpr(Combine(Stack([bd, slow_silent_seq]))).can_loop())
}
