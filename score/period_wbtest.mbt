///|
test "PatternExpr::entry_period computes exact periods across structural combinators" {
  let bd = PatternExpr(Play(@palette.Note(@palette.default_sound)))
  let sd = PatternExpr(Play(@palette.Note(@palette.default_sound, pitch=64.0)))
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

  let slow_bd = PatternExpr(Combine(Slow(bd, two)))
  let fast_sd = PatternExpr(Combine(Fast(sd, three_halves)))

  assert_eq(bd.entry_period(), Some(@pattern.Period::one()))
  assert_eq(silent.entry_period(), Some(@pattern.Period::one()))
  assert_eq(
    slow_bd.entry_period(),
    Some(@pattern.Period(@time.Rational::from_int(2))),
  )
  assert_eq(
    fast_sd.entry_period(),
    Some(@pattern.Period(@time.Rational(2L, 3L))),
  )
  assert_eq(
    PatternExpr(Combine(Sequence([slow_bd, fast_sd]))).entry_period(),
    Some(@pattern.Period(@time.Rational::from_int(2))),
  )
  assert_eq(
    PatternExpr(Combine(Iter(bd, four))).entry_period(),
    Some(@pattern.Period(@time.Rational::from_int(4))),
  )
  assert_eq(
    PatternExpr(Combine(LoopCycle(slow_bd, loop_span))).entry_period(),
    Some(@pattern.Period(@time.Rational::from_int(3))),
  )
  assert_eq(
    PatternExpr(Combine(Scramble(fast_sd, scramble))).entry_period(),
    Some(@pattern.Period(@time.Rational::from_int(2))),
  )
  assert_eq(
    PatternExpr(Combine(Scramble(fast_sd, id_scramble))).entry_period(),
    fast_sd.entry_period(),
  )
  assert_eq(
    PatternExpr(Combine(Ply(slow_bd, ply2))).entry_period(),
    slow_bd.entry_period(),
  )
  assert_eq(
    PatternExpr(Combine(Euclid(fast_sd, rhythm))).entry_period(),
    Some(@pattern.Period(@time.Rational::from_int(2))),
  )
  assert_eq(
    PatternExpr(Combine(Euclid(slow_bd, silent_rhythm))).entry_period(),
    Some(@pattern.Period::one()),
  )
  assert_eq(
    PatternExpr(Combine(Degrade(slow_bd, prob, None))).entry_period(),
    slow_bd.entry_period(),
  )
  assert_eq(
    PatternExpr(Combine(Every(slow_bd, fast_sd, four))).entry_period(),
    slow_bd.entry_period(),
  )
}

///|
test "PatternExpr::repeat tracks steady, periodic, and varying patterns" {
  let bd = PatternExpr(Play(@palette.Note(@palette.default_sound)))
  let silent = PatternExpr(Combine(Silence))
  let two = @pattern.TimeScale(@time.Rational::from_int(2))
  let slow_bd = PatternExpr(Combine(Slow(bd, two)))
  let ramp_input : PatternTree[ControlInput] = Leaf(
    Signal(Ramp, low=0.0, high=1.0, rate=@pattern.TimeScale::unit()),
  )
  let sine_input : PatternTree[ControlInput] = Leaf(
    Signal(Sine, low=0.0, high=1.0, rate=two),
  )

  assert_eq(silent.repeat(), @pattern.Repeat::steady())
  assert_eq(bd.repeat(), @pattern.Repeat::every(@pattern.Period::one()))
  assert_eq(
    slow_bd.repeat(),
    @pattern.Repeat::every(@pattern.Period(@time.Rational::from_int(2))),
  )
  assert_eq(
    PatternExpr(Control(bd, Common(Gain), ramp_input)).repeat(),
    bd.repeat() & @pattern.Repeat::once_until(@time.Rational::from_int(1)),
  )
  assert_eq(
    PatternExpr(Control(bd, Common(Gain), sine_input)).repeat(),
    @pattern.Repeat::every(@pattern.Period::one()),
  )
}

///|
test "PatternExpr::entry_period and repeat handle shared DAG without exponential blowup" {
  let mut node = PatternExpr(Play(@palette.Note(@palette.default_sound)))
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
  let bd = PatternExpr(Play(@palette.Note(@palette.default_sound)))
  let slow_2000 = PatternExpr(
    Combine(Slow(bd, @pattern.TimeScale(@time.Rational::from_int(2000)))),
  )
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
  assert_eq(
    stacked.repeat(),
    @pattern.Repeat::every(
      @pattern.Period(@time.Rational::from_int64(5743686772022436925L)),
    ),
  )
}

///|
test "PatternExpr::can_loop enforces MAX_PERIOD boundary per layer" {
  let bd = PatternExpr(Play(@palette.Note(@palette.default_sound)))
  let slow_33 = PatternExpr(
    Combine(Slow(bd, @pattern.TimeScale(@time.Rational::from_int(33)))),
  )
  let slow_37 = PatternExpr(
    Combine(Slow(bd, @pattern.TimeScale(@time.Rational::from_int(37)))),
  )
  let slow_longest = PatternExpr(
    Combine(
      Slow(bd, @pattern.TimeScale(@time.Rational(@pattern.MAX_PERIOD, 1L))),
    ),
  )
  let slow_longer = PatternExpr(
    Combine(
      Slow(bd, @pattern.TimeScale(@time.Rational(@pattern.MAX_PERIOD + 1L, 1L))),
    ),
  )
  let ok_stack = PatternExpr(Combine(Stack([slow_33, slow_longest])))
  let over_stack = PatternExpr(Combine(Stack([slow_33, slow_longer])))
  let coprime_stack = PatternExpr(Combine(Stack([slow_33, slow_37])))
  let controlled_coprime = PatternExpr(
    Control(coprime_stack, Common(Gain), Leaf(Value(0.5))),
  )
  let jux_over = PatternExpr(Jux(slow_longer, slow_33))
  let jux_ok = PatternExpr(Jux(slow_33, slow_longest))
  assert_true(slow_longest.can_loop())
  assert_false(slow_longer.can_loop())
  assert_true(ok_stack.can_loop())
  assert_false(over_stack.can_loop())
  assert_true(coprime_stack.can_loop())
  assert_true(controlled_coprime.can_loop())
  assert_false(jux_over.can_loop())
  assert_true(jux_ok.can_loop())
}

///|
test "PatternExpr::can_loop memoizes shared Stack DAGs without exponential blowup" {
  let bd = PatternExpr(Play(@palette.Note(@palette.default_sound)))
  let mut node = bd
  for _ in 0..<24 {
    node = PatternExpr(Combine(Stack([node, node])))
  }
  assert_true(node.can_loop())
}

///|
test "PatternExpr::can_loop applies transforms per Stack layer and matches silent sequence rules" {
  let bd = PatternExpr(Play(@palette.Note(@palette.default_sound)))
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
      Slow(
        silent_seq,
        @pattern.TimeScale(@time.Rational(@pattern.MAX_PERIOD + 1L, 1L)),
      ),
    ),
  )
  assert_false(PatternExpr(Combine(Stack([bd, slow_silent_seq]))).can_loop())
}

///|
test "fixed control and constant control pattern do not extend repetition period (#797)" {
  let fast8 = note(60.0).fast(8)
  assert_eq(fast8.slow(8).expr().repeat(), @pattern.Repeat::every_cycle())
  assert_eq(
    fast8.gain(0.5).slow(8).expr().repeat(),
    @pattern.Repeat::every_cycle(),
  )
  assert_eq(
    fast8.gain(steps([0.5])).slow(8).expr().repeat(),
    @pattern.Repeat::every_cycle(),
  )
  assert_eq(
    fast8.pan(0).slow(8).expr().repeat(),
    @pattern.Repeat::every_cycle(),
  )
  assert_eq(fast8.pan(0).slow(4).expr().repeat(), fast8.slow(4).expr().repeat())
  assert_eq(
    fast8.gain(steps([0.5, 0.8])).slow(8).expr().repeat(),
    @pattern.Repeat::every(@pattern.Period::whole(@time.CycleCount(8))),
  )
}
