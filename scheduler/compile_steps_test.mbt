///|
fn compile_test_query_trace(
  pattern : @pattern.Pat[Int32],
  tempo : @transport.Tempo,
  sample_rate : @transport.SampleRate,
  partition : Array[Int32],
  until : Int64,
) -> Array[(Int64, Int32)] raise {
  let clock = @transport.Clock::at_start(tempo, sample_rate)
  let found : Array[(Int64, Int32)] = []
  for i = 0; clock.sample() < until; i = i + 1 {
    let wanted = partition[i % partition.length()].to_int64()
    let length = if wanted < until - clock.sample() {
      wanted
    } else {
      until - clock.sample()
    }
    let begin = @time.Rational(clock.position_num(), clock.position_den())
    assert_true(clock.advance(length.to_int().reinterpret_as_uint()) is None)
    let span = @pattern.TimeSpan(
      begin,
      @time.Rational(clock.position_num(), clock.position_den()),
    )
    for event in pattern.query(span) {
      guard event.whole is Some(whole) && span.contains(whole.begin) else {
        continue
      }
      guard @transport.reachable(whole.begin) is Some(reachable) else {
        fail("unreachable onset")
      }
      let at = clock.sample_at(reachable)
      if at < until {
        found.push((at, event.value))
      }
    }
  }
  found
}

///|
fn compile_test_sequencer_trace(
  steps : @transport.Steps[Int32],
  tempo : @transport.Tempo,
  sample_rate : @transport.SampleRate,
  partition : Array[Int32],
  until : Int64,
) -> Array[(Int64, Int32)] raise {
  let sequencer = @transport.Sequencer::Sequencer(steps, tempo, sample_rate~)
  sequencer.start()
  let trace : Array[(Int64, Int32)] = []
  let mut sample = 0L
  let mut i = 0
  while sample < until {
    let wanted = partition[i % partition.length()].to_int64()
    let length = if wanted < until - sample { wanted } else { until - sample }
    let frames = @transport.BlockFrames::BlockFrames(length.to_int())
    guard sequencer.begin_block(frames) is None else { fail("begin_block") }
    while sequencer.next_onset() is Some(payload) {
      trace.push((sample + sequencer.onset_offset().to_int64(), payload))
    }
    sample += length
    i += 1
  }
  trace
}

///|
fn compile_test_steps_to_array(
  steps : @transport.Steps[Int32],
) -> Array[Int32?] {
  let out : Array[Int32?] = []
  for _, v in steps {
    out.push(v)
  }
  out
}

///|
fn compile_test_scale(num : Int64, den : Int64) -> @pattern.TimeScale {
  @pattern.TimeScale::new(@time.Rational(num, den)).unwrap()
}

///|
fn[T] compile_steps_err(
  pat : @pattern.Pat[T],
  steps~ : Int32,
) -> @scheduler.StepCompileError? {
  try {
    ignore(@scheduler.compile_steps(pat, steps~))
    None
  } catch {
    err => Some(err)
  }
}

///|
fn[T] compile_steps_auto_err(
  pat : @pattern.Pat[T],
  max_steps~ : Int32 = @transport.MAX_STEPS,
) -> @scheduler.StepCompileError? {
  try {
    ignore(@scheduler.compile_steps_auto(pat, max_steps~))
    None
  } catch {
    err => Some(err)
  }
}

///|
test "compile_steps handles silence, pure, sequence, and refined grids" {
  let silent = @scheduler.compile_steps(
    (@pattern.Pat::silence() : @pattern.Pat[Int32]),
    steps=4,
  )
  assert_eq(compile_test_steps_to_array(silent), [None, None, None, None])

  let silent_auto = @scheduler.compile_steps_auto(
    (@pattern.Pat::silence() : @pattern.Pat[Int32]),
  )
  assert_eq(compile_test_steps_to_array(silent_auto), [None])

  let pure = @scheduler.compile_steps(@pattern.Pat::pure(42), steps=4)
  assert_eq(compile_test_steps_to_array(pure), [Some(42), None, None, None])

  let pure_auto = @scheduler.compile_steps_auto(@pattern.Pat::pure(42))
  assert_eq(compile_test_steps_to_array(pure_auto), [Some(42)])

  let seq = @pattern.sequence([
    @pattern.Pat::pure(1),
    @pattern.Pat::silence(),
    @pattern.Pat::pure(3),
    @pattern.Pat::silence(),
  ])
  let exact = @scheduler.compile_steps(seq, steps=4)
  assert_eq(compile_test_steps_to_array(exact), [Some(1), None, Some(3), None])
  let refined = @scheduler.compile_steps(seq, steps=8)
  assert_eq(compile_test_steps_to_array(refined), [
    Some(1),
    None,
    None,
    None,
    Some(3),
    None,
    None,
    None,
  ])
  // Auto-grid picks the coarsest exact grid (2 steps: onsets at 0 and 1/2).
  let auto = @scheduler.compile_steps_auto(seq)
  assert_eq(compile_test_steps_to_array(auto), [Some(1), Some(3)])
}

///|
test "compile_steps handles euclid with rotation, fast, rev, weighted, and non-colliding stack" {
  let rhythm = @pattern.EuclidRhythm::new(pulses=3, steps=8, rotation=2).unwrap()
  let euclid_pat = @pattern.Pat::pure(7).euclid(rhythm)
  let euclid_steps = @scheduler.compile_steps(euclid_pat, steps=8)
  assert_eq(euclid_steps.length(), 8)

  let tempo = @transport.Tempo(120.0)
  let rate = @transport.SampleRate(48000.0)
  // 3 full cycles at 120 BPM (2 s/cycle at 4 beats/cycle -> 288000 samples).
  let until = 288000L
  for partition in [[1], [17], [64], [128], [256], [1, 17, 64, 128, 256]] {
    let expected = compile_test_query_trace(
      euclid_pat, tempo, rate, partition, until,
    )
    let actual = compile_test_sequencer_trace(
      euclid_steps, tempo, rate, partition, until,
    )
    assert_eq(actual, expected)
  }

  // Weighted sequence: [1, 2, 1] -> onsets at 0, 1/4, 3/4.
  let weighted = @pattern.sequence_weighted(
    @pattern.WeightedSlots::new([
      (@pattern.Pat::pure(10), 1),
      (@pattern.Pat::pure(20), 2),
      (@pattern.Pat::pure(30), 1),
    ]).unwrap(),
  )
  let weighted_steps = @scheduler.compile_steps_auto(weighted)
  assert_eq(compile_test_steps_to_array(weighted_steps), [
    Some(10),
    Some(20),
    None,
    Some(30),
  ])

  // fast(2) + rev()
  let transformed = @pattern.sequence([
      @pattern.Pat::pure(1),
      @pattern.Pat::pure(2),
      @pattern.Pat::silence(),
    ])
    .fast(compile_test_scale(2L, 1L))
    .rev()
  let transformed_steps = @scheduler.compile_steps_auto(transformed)
  assert_eq(transformed_steps.length(), 6)
  let expected = compile_test_query_trace(
    transformed,
    tempo,
    rate,
    [17, 128],
    until,
  )
  let actual = compile_test_sequencer_trace(
    transformed_steps,
    tempo,
    rate,
    [17, 128],
    until,
  )
  assert_eq(actual, expected)

  // Non-colliding stack compiles cleanly.
  let disjoint = @pattern.stack([
    @pattern.sequence([@pattern.Pat::pure(1), @pattern.Pat::silence()]),
    @pattern.sequence([@pattern.Pat::silence(), @pattern.Pat::pure(2)]),
  ])
  let disjoint_steps = @scheduler.compile_steps(disjoint, steps=2)
  assert_eq(compile_test_steps_to_array(disjoint_steps), [Some(1), Some(2)])

  // slow(2).fast(2) cancels back to period 1.
  let cancelled = @pattern.sequence([
      @pattern.Pat::pure(1),
      @pattern.Pat::pure(2),
    ])
    .slow(compile_test_scale(2L, 1L))
    .fast(compile_test_scale(2L, 1L))
  let cancelled_steps = @scheduler.compile_steps(cancelled, steps=2)
  assert_eq(compile_test_steps_to_array(cancelled_steps), [Some(1), Some(2)])

  // every(1, ...) and degrade_by(0.0 / 1.0) are 1-cycle periodic.
  let every1 = @pattern.every(
    @pattern.CycleCount::new(1).unwrap(),
    p => p.rev(),
    @pattern.sequence([@pattern.Pat::pure(1), @pattern.Pat::pure(2)]),
  )
  assert_eq(
    compile_test_steps_to_array(@scheduler.compile_steps(every1, steps=2)),
    [Some(2), Some(1)],
  )
  let keep_all = @pattern.Pat::pure(9).degrade_by(
    @pattern.Probability::new(0.0).unwrap(),
  )
  assert_eq(
    compile_test_steps_to_array(@scheduler.compile_steps(keep_all, steps=1)),
    [Some(9)],
  )
  let drop_all = @pattern.Pat::pure(9).degrade_by(
    @pattern.Probability::new(1.0).unwrap(),
  )
  assert_eq(
    compile_test_steps_to_array(@scheduler.compile_steps(drop_all, steps=1)),
    [None],
  )
}

///|
test "compile_steps refuses invalid step counts, off-grid, simultaneous, continuous, and non-1-cycle patterns" {
  let seq3 = @pattern.sequence([
    @pattern.Pat::pure(1),
    @pattern.Pat::pure(2),
    @pattern.Pat::pure(3),
  ])

  // InvalidStepCount
  assert_eq(
    compile_steps_err(seq3, steps=0),
    Some(@scheduler.StepCompileError::InvalidStepCount),
  )
  assert_eq(
    compile_steps_err(seq3, steps=-3),
    Some(@scheduler.StepCompileError::InvalidStepCount),
  )
  assert_eq(
    compile_steps_err(seq3, steps=@transport.MAX_STEPS + 1),
    Some(@scheduler.StepCompileError::InvalidStepCount),
  )
  assert_eq(
    compile_steps_auto_err(seq3, max_steps=0),
    Some(@scheduler.StepCompileError::InvalidStepCount),
  )
  assert_eq(
    compile_steps_auto_err(seq3, max_steps=2),
    Some(@scheduler.StepCompileError::InvalidStepCount),
  )
  // Overflow / limit exceed in auto-grid LCM: 257 * 256 = 65792 > 65536.
  let high_lcm = @pattern.stack([
    @pattern.sequence(
      Array::makei(257, i => {
        if i == 1 {
          @pattern.Pat::pure(1)
        } else {
          @pattern.Pat::silence()
        }
      }),
    ),
    @pattern.sequence(
      Array::makei(256, i => {
        if i == 1 {
          @pattern.Pat::pure(2)
        } else {
          @pattern.Pat::silence()
        }
      }),
    ),
  ])
  assert_eq(
    compile_steps_auto_err(high_lcm),
    Some(@scheduler.StepCompileError::InvalidStepCount),
  )

  // OffGridOnset (never rounded)
  assert_eq(
    compile_steps_err(seq3, steps=4),
    Some(@scheduler.StepCompileError::OffGridOnset(@time.Rational(1L, 3L))),
  )
  // gate(1/2).rev() moves onsets to 1/4 and 3/4, off a 2-step grid.
  let gated_rev = @pattern.sequence([
      @pattern.Pat::pure(1),
      @pattern.Pat::pure(2),
    ])
    .gate(@pattern.GateFraction::new(@time.Rational(1L, 2L)).unwrap())
    .rev()
  assert_eq(
    compile_steps_err(gated_rev, steps=2),
    Some(@scheduler.StepCompileError::OffGridOnset(@time.Rational(3L, 4L))),
  )
  assert_eq(
    compile_test_steps_to_array(@scheduler.compile_steps_auto(gated_rev)),
    [None, Some(2), None, Some(1)],
  )

  // SimultaneousOnset
  let colliding = @pattern.stack([@pattern.Pat::pure(1), @pattern.Pat::pure(2)])
  assert_eq(
    compile_steps_err(colliding, steps=4),
    Some(@scheduler.StepCompileError::SimultaneousOnset(@time.Rational(0L, 1L))),
  )
  assert_eq(
    compile_steps_auto_err(colliding),
    Some(@scheduler.StepCompileError::SimultaneousOnset(@time.Rational(0L, 1L))),
  )

  // NotOneCycle
  assert_eq(
    compile_steps_err(seq3.slow(compile_test_scale(2L, 1L)), steps=6),
    Some(@scheduler.StepCompileError::NotOneCycle),
  )
  assert_eq(
    compile_steps_err(seq3.fast(compile_test_scale(3L, 2L)), steps=9),
    Some(@scheduler.StepCompileError::NotOneCycle),
  )
  assert_eq(
    compile_steps_err(
      @pattern.every(@pattern.CycleCount::new(2).unwrap(), p => p.rev(), seq3),
      steps=3,
    ),
    Some(@scheduler.StepCompileError::NotOneCycle),
  )
  assert_eq(
    compile_steps_err(
      seq3.degrade_by(@pattern.Probability::new(0.5).unwrap()),
      steps=3,
    ),
    Some(@scheduler.StepCompileError::NotOneCycle),
  )
  assert_eq(
    compile_steps_err(@pattern.Pat::from_query(seq3.query), steps=3),
    Some(@scheduler.StepCompileError::NotOneCycle),
  )

  // Unbounded continuous(key, f) has unknown periodicity -> NotOneCycle.
  let cont_unbounded = @pattern.continuous(@control.Gain, t => t)
  assert_false(cont_unbounded.repeats_every_cycle())
  assert_eq(
    compile_steps_err(cont_unbounded, steps=4),
    Some(@scheduler.StepCompileError::NotOneCycle),
  )
  assert_eq(
    compile_steps_auto_err(cont_unbounded),
    Some(@scheduler.StepCompileError::NotOneCycle),
  )

  // ContinuousEvent: a 1-cycle-periodic continuous signal still has whole=None.
  let cont_periodic = @pattern.PatternDoc::continuous(
      id=@identity.PatternNodeId::from_string("cont_periodic"),
      key=@control.Gain,
      f=(t, _) => t - t.floor(),
      signature="saw",
      period=Some(@pattern.Period::one()),
    )
    .lower()
    .pat()
  assert_true(cont_periodic.repeats_every_cycle())
  assert_eq(
    compile_steps_err(cont_periodic, steps=4),
    Some(@scheduler.StepCompileError::ContinuousEvent),
  )
  assert_eq(
    compile_steps_auto_err(cont_periodic),
    Some(@scheduler.StepCompileError::ContinuousEvent),
  )

  // Additional max_steps bounds checks.
  assert_eq(
    compile_steps_auto_err(seq3, max_steps=-1),
    Some(@scheduler.StepCompileError::InvalidStepCount),
  )
  assert_eq(
    compile_steps_auto_err(seq3, max_steps=@transport.MAX_STEPS + 1),
    Some(@scheduler.StepCompileError::InvalidStepCount),
  )

  // Messages are non-empty for every error variant.
  for
    err in [
      @scheduler.StepCompileError::InvalidStepCount,
      @scheduler.StepCompileError::NotOneCycle,
      @scheduler.StepCompileError::ContinuousEvent,
      @scheduler.StepCompileError::OffGridOnset(@time.Rational(1L, 3L)),
      @scheduler.StepCompileError::SimultaneousOnset(@time.Rational(0L, 1L)),
    ] {
    assert_true(err.message().length() > 0)
  }
}

///|
fn compile_test_build_pattern(
  kind : UInt32,
  steps_raw : UInt32,
  pulses_raw : UInt32,
  rot_raw : UInt32,
  rests : UInt64,
  transforms : UInt32,
) -> @pattern.Pat[Int32] {
  let n = (steps_raw % 16U).reinterpret_as_int() + 1
  let base : @pattern.Pat[Int32] = match kind % 3U {
    0U => {
      // sequence with rests
      let items : Array[@pattern.Pat[Int32]] = []
      for i in 0..<n {
        if (rests >> i) % 2UL == 1UL {
          items.push(@pattern.Pat::silence())
        } else {
          items.push(@pattern.Pat::pure(i + 1))
        }
      }
      @pattern.sequence(items)
    }
    1U => {
      // euclid with rotation
      let pulses = (pulses_raw % n.reinterpret_as_uint()).reinterpret_as_int() +
        1
      let rotation = (rot_raw % n.reinterpret_as_uint()).reinterpret_as_int()
      let rhythm = @pattern.EuclidRhythm::new(pulses~, steps=n, rotation~).unwrap()
      @pattern.Pat::pure(pulses * 100 + n).euclid(rhythm)
    }
    _ => {
      // nested sequence (subdivisions + rests)
      let outer_n = (steps_raw % 6U).reinterpret_as_int() + 1
      let items : Array[@pattern.Pat[Int32]] = []
      for i in 0..<outer_n {
        if (rests >> i) % 3UL == 0UL {
          items.push(@pattern.Pat::silence())
        } else if (rests >> i) % 3UL == 1UL {
          items.push(@pattern.Pat::pure(i + 1))
        } else {
          let sub_n = (pulses_raw % 3U).reinterpret_as_int() + 2
          let sub = Array::makei(sub_n, j => @pattern.Pat::pure(i * 10 + j + 1))
          items.push(@pattern.sequence(sub))
        }
      }
      @pattern.sequence(items)
    }
  }
  let mut pat = base
  let fast_factor = (transforms % 3U).reinterpret_as_int() + 1
  if fast_factor > 1 {
    pat = pat.fast(compile_test_scale(fast_factor.to_int64(), 1L))
  }
  if transforms / 3U % 2U == 1U {
    pat = pat.rev()
  }
  pat
}

///|
test "prop: compiled sequencer trace equals pattern query trace for sequence, euclid, rests, and transforms" {
  @qc.quick_check_fn_error((
    values : (
      (UInt32, UInt32, UInt32, UInt32),
      (UInt64, UInt32, UInt32, UInt32),
      Array[UInt32],
    ),
  ) => {
    let (
      (kind, steps_raw, pulses_raw, rot_raw),
      (rests, transforms, rate_raw, milli_raw),
      raw_blocks,
    ) = values
    let pat = compile_test_build_pattern(
      kind, steps_raw, pulses_raw, rot_raw, rests, transforms,
    )
    let compiled = @scheduler.compile_steps_auto(pat)
    let rate = (rate_raw.to_uint64() % 96000UL).reinterpret_as_int64() + 1000L
    let milli = (milli_raw.to_uint64() % 400000UL).reinterpret_as_int64() +
      20000L
    let tempo = @transport.Tempo(milli.to_double() / 1000.0)
    let sample_rate = @transport.SampleRate(rate.to_double())
    let partition = [
      for l in raw_blocks => {
        if l % 2U == 0U {
          [1, 17, 64, 128, 256][(l / 2U % 5U).reinterpret_as_int()]
        } else {
          (l % 512U).reinterpret_as_int() + 1
        }
      }
    ]
    let blocks = if partition.is_empty() { [1, 17, 128] } else { partition }
    // Cover multiple cycles while staying fast.
    let until = 16000L
    let found = compile_test_query_trace(pat, tempo, sample_rate, blocks, until)
    let played = compile_test_sequencer_trace(
      compiled, tempo, sample_rate, blocks, until,
    )
    played.sort()
    found.sort()
    assert_eq(played, found)
    true
  })
}

///|
test "prop: off-grid patterns are refused and accepted patterns are never altered" {
  @qc.quick_check_fn_error((
    values : (UInt32, UInt32, UInt32, UInt32, UInt64, UInt32),
  ) => {
    let (kind, steps_raw, pulses_raw, rot_raw, rests, target_raw) = values
    let pat = compile_test_build_pattern(
      kind, steps_raw, pulses_raw, rot_raw, rests, 0U,
    )
    let target = (target_raw % 64U).reinterpret_as_int() + 1
    let cycle = @pattern.TimeSpan(
      @time.Rational::from_int(0),
      @time.Rational::from_int(1),
    )
    let expected_onsets : Array[(@time.Rational, Int32)] = []
    let mut all_on_grid = true
    for ev in pat.query(cycle) {
      guard ev.whole is Some(whole) && cycle.contains(whole.begin) else {
        continue
      }
      if target.to_int64() % whole.begin.den != 0L {
        all_on_grid = false
      }
      expected_onsets.push((whole.begin, ev.value))
    }
    let result = Ok(@scheduler.compile_steps(pat, steps=target)) catch {
      err => Err(err)
    }
    match result {
      Ok(compiled) => {
        assert_true(all_on_grid)
        assert_eq(compiled.length(), target)
        let actual_onsets : Array[(@time.Rational, Int32)] = []
        for idx, slot in compiled {
          if slot is Some(v) {
            actual_onsets.push(
              (@time.Rational(idx.to_int64(), target.to_int64()), v),
            )
          }
        }
        expected_onsets.sort()
        actual_onsets.sort()
        assert_eq(actual_onsets, expected_onsets)
      }
      Err(@scheduler.StepCompileError::OffGridOnset(onset)) => {
        assert_false(all_on_grid)
        assert_true(target.to_int64() % onset.den != 0L)
      }
      Err(_) => fail("unexpected compile error")
    }
    true
  })
}

///|
test "prop: non-1-cycle and simultaneous patterns are always refused" {
  @qc.quick_check_fn_error((values : (UInt32, UInt32, UInt32, UInt32)) => {
    let (n_raw, slow_raw, every_raw, prob_raw) = values
    let n = (n_raw % 8U).reinterpret_as_int() + 1
    let base = @pattern.sequence(Array::makei(n, i => @pattern.Pat::pure(i)))

    // slow(k) for k >= 2
    let k = (slow_raw % 7U).reinterpret_as_int().to_int64() + 2L
    assert_eq(
      compile_steps_auto_err(base.slow(compile_test_scale(k, 1L))),
      Some(@scheduler.StepCompileError::NotOneCycle),
    )

    // every(m, rev, base) for m >= 2
    let m = (every_raw % 7U).reinterpret_as_int() + 2
    assert_eq(
      compile_steps_auto_err(
        @pattern.every(@pattern.CycleCount::new(m).unwrap(), p => p.rev(), base),
      ),
      Some(@scheduler.StepCompileError::NotOneCycle),
    )

    // degrade_by(p) for 0 < p < 1
    let p = ((prob_raw % 99U).reinterpret_as_int() + 1).to_double() / 100.0
    assert_eq(
      compile_steps_auto_err(
        base.degrade_by(@pattern.Probability::new(p).unwrap()),
      ),
      Some(@scheduler.StepCompileError::NotOneCycle),
    )

    // simultaneous onsets on step 0
    let stacked = @pattern.stack([base, @pattern.Pat::pure(999)])
    assert_eq(
      compile_steps_auto_err(stacked),
      Some(
        @scheduler.StepCompileError::SimultaneousOnset(@time.Rational(0L, 1L)),
      ),
    )
    true
  })
}

///|
test "compiled Steps play in lockstep on shared Clock via StepCursor" {
  let kick_pat = @pattern.Pat::pure(1).euclid(
    @pattern.EuclidRhythm::new(pulses=3, steps=8, rotation=0).unwrap(),
  )
  let hat_pat = @pattern.Pat::pure(2).euclid(
    @pattern.EuclidRhythm::new(pulses=5, steps=8, rotation=1).unwrap(),
  )
  let kick_steps = @scheduler.compile_steps(kick_pat, steps=8)
  let hat_steps = @scheduler.compile_steps(hat_pat, steps=8)
  let tempo = @transport.Tempo(125.0)
  let rate = @transport.SampleRate(48000.0)
  let clock = @transport.Clock::at_start(tempo, rate)
  let kick_cursor = @transport.StepCursor(kick_steps, clock)
  let hat_cursor = @transport.StepCursor(hat_steps, clock)
  clock.start()
  let partition = [17, 64, 128, 256]
  let until = 200000L
  let kick_trace : Array[(Int64, Int32)] = []
  let hat_trace : Array[(Int64, Int32)] = []
  let mut sample = 0L
  let mut i = 0
  while sample < until {
    let wanted = partition[i % partition.length()].to_int64()
    let length = if wanted < until - sample { wanted } else { until - sample }
    let frames = @transport.BlockFrames::BlockFrames(length.to_int())
    assert_true(clock.begin_block(frames) is None)
    assert_true(kick_cursor.begin_block() is None)
    assert_true(hat_cursor.begin_block() is None)
    while kick_cursor.next_onset() is Some(v) {
      kick_trace.push((sample + kick_cursor.onset_offset().to_int64(), v))
    }
    while hat_cursor.next_onset() is Some(v) {
      hat_trace.push((sample + hat_cursor.onset_offset().to_int64(), v))
    }
    sample += length
    i += 1
  }
  assert_eq(
    kick_trace,
    compile_test_query_trace(kick_pat, tempo, rate, partition, until),
  )
  assert_eq(
    hat_trace,
    compile_test_query_trace(hat_pat, tempo, rate, partition, until),
  )
}

///|
test "repeats_every_cycle and compile_steps soundness across jux, every, merge_values, and merge_control" {
  let two = compile_test_scale(2L, 1L)

  // 1. jux(slow(2)) on a 1/2-cycle pattern has true repeat period 1, so outer slow(2)
  //    has true period 2 (right channel fires only on even cycles) -> NotOneCycle.
  let half_cycle_ctrl = @pattern.sequence([
    @pattern.Pat::silence(),
    @pattern.Pat::pure(@pattern.ControlMap::empty()),
  ]).fast(two)
  let jux_slowed = half_cycle_ctrl.jux(p => p.slow(two)).slow(two)
  assert_false(jux_slowed.repeats_every_cycle())
  assert_eq(
    compile_steps_err(jux_slowed, steps=2),
    Some(@scheduler.StepCompileError::NotOneCycle),
  )

  // 2. every(1, slow(2), pure.fast(2)).slow(2) has true period 2 -> NotOneCycle.
  let every1_slowed = @pattern.every(
    @pattern.CycleCount::new(1).unwrap(),
    p => p.slow(two),
    @pattern.Pat::pure(1).fast(two),
  ).slow(two)
  assert_false(every1_slowed.repeats_every_cycle())
  assert_eq(
    compile_steps_err(every1_slowed, steps=1),
    Some(@scheduler.StepCompileError::NotOneCycle),
  )

  // 3. every(2, fast(2), pure(1)).fast(2) IS genuinely 1-cycle periodic (period 2 / 2 = 1).
  let every2_fast2 = @pattern.every(
    @pattern.CycleCount::new(2).unwrap(),
    p => p.fast(two),
    @pattern.Pat::pure(1),
  ).fast(two)
  assert_true(every2_fast2.repeats_every_cycle())
  let every2_steps = @scheduler.compile_steps_auto(every2_fast2)
  assert_eq(compile_test_steps_to_array(every2_steps), [
    Some(1),
    Some(1),
    Some(1),
    None,
  ])
  let tempo = @transport.Tempo(120.0)
  let rate = @transport.SampleRate(48000.0)
  assert_eq(
    compile_test_sequencer_trace(every2_steps, tempo, rate, [17, 128], 200000L),
    compile_test_query_trace(every2_fast2, tempo, rate, [17, 128], 200000L),
  )

  // 4. PatternDoc::merge_values(fast(2, pure), 1-cycle seq).slow(2) has true period 2 -> NotOneCycle.
  let mv_left = @pattern.PatternDoc::pure(
    id=@identity.PatternNodeId::from_string("mv_left"),
    value=@pattern.ControlMap::empty(),
  ).fast(id=@identity.PatternNodeId::from_string("mv_fast"), factor=two)
  let mv_right = @pattern.PatternDoc::sequence(
    id=@identity.PatternNodeId::from_string("mv_right"),
    docs=[
      @pattern.PatternDoc::pure(
        id=@identity.PatternNodeId::from_string("mv_r1"),
        value=0.25,
      ),
      @pattern.PatternDoc::pure(
        id=@identity.PatternNodeId::from_string("mv_r2"),
        value=0.75,
      ),
    ],
  )
  let mv_slowed = @pattern.PatternDoc::merge_values(
      id=@identity.PatternNodeId::from_string("mv_merge"),
      left=mv_left,
      right=mv_right,
      apply=(c, g) => c.set(@control.Gain, g),
    )
    .slow(id=@identity.PatternNodeId::from_string("mv_slow"), factor=two)
    .lower()
    .pat()
  assert_false(mv_slowed.repeats_every_cycle())
  assert_eq(
    compile_steps_err(mv_slowed, steps=1),
    Some(@scheduler.StepCompileError::NotOneCycle),
  )

  // 5. PatternDoc::merge_control with multi-cycle, unbounded continuous, or one-shot provider -> NotOneCycle.
  let mc_base = @pattern.PatternDoc::pure(
    id=@identity.PatternNodeId::from_string("mc_base"),
    value=@pattern.ControlMap::empty(),
  )
  let mc_ctrl_seq = @pattern.PatternDoc::sequence(
    id=@identity.PatternNodeId::from_string("mc_cseq"),
    docs=[
      @pattern.PatternDoc::control_atom(
        id=@identity.PatternNodeId::from_string("mc_c1"),
        key=@control.Gain,
        value=0.25,
      ),
      @pattern.PatternDoc::control_atom(
        id=@identity.PatternNodeId::from_string("mc_c2"),
        key=@control.Gain,
        value=0.75,
      ),
    ],
  )
  let mc_slow_provider = @pattern.PatternDoc::merge_control(
      id=@identity.PatternNodeId::from_string("mc_m1"),
      left=mc_base,
      right=mc_ctrl_seq.slow(
        id=@identity.PatternNodeId::from_string("mc_cslow"),
        factor=two,
      ),
    )
    .lower()
    .pat()
  assert_false(mc_slow_provider.repeats_every_cycle())
  assert_eq(
    compile_steps_err(mc_slow_provider, steps=1),
    Some(@scheduler.StepCompileError::NotOneCycle),
  )

  let mc_ramp_provider = @pattern.PatternDoc::merge_control(
      id=@identity.PatternNodeId::from_string("mc_m2"),
      left=mc_base,
      right=@pattern.PatternDoc::continuous(
        id=@identity.PatternNodeId::from_string("mc_ramp"),
        key=@control.Gain,
        f=(t, _) => t,
        signature="ramp",
      ),
    )
    .lower()
    .pat()
  assert_false(mc_ramp_provider.repeats_every_cycle())
  assert_eq(
    compile_steps_err(mc_ramp_provider, steps=1),
    Some(@scheduler.StepCompileError::NotOneCycle),
  )

  let mc_once_provider = @pattern.PatternDoc::merge_control(
      id=@identity.PatternNodeId::from_string("mc_m3"),
      left=mc_base,
      right=@pattern.PatternDoc::once(
        id=@identity.PatternNodeId::from_string("mc_once"),
        key=@control.Gain,
        f=(t, _) => t,
        signature="once_ramp",
      ),
    )
    .lower()
    .pat()
  assert_false(mc_once_provider.repeats_every_cycle())
  assert_eq(
    compile_steps_err(mc_once_provider, steps=1),
    Some(@scheduler.StepCompileError::NotOneCycle),
  )

  // PatternDoc::merge_control(fast(2, pure), 1-cycle seq).slow(2) has true period 2 -> NotOneCycle.
  let mc_fast_then_slow = @pattern.PatternDoc::merge_control(
      id=@identity.PatternNodeId::from_string("mc_m4"),
      left=mc_base.fast(
        id=@identity.PatternNodeId::from_string("mc_fast"),
        factor=two,
      ),
      right=mc_ctrl_seq,
    )
    .slow(id=@identity.PatternNodeId::from_string("mc_outer_slow"), factor=two)
    .lower()
    .pat()
  assert_false(mc_fast_then_slow.repeats_every_cycle())
  assert_eq(
    compile_steps_err(mc_fast_then_slow, steps=1),
    Some(@scheduler.StepCompileError::NotOneCycle),
  )

  // PatternDoc::merge_control with 1-cycle discrete control compiles cleanly.
  let mc_ok = @pattern.PatternDoc::merge_control(
      id=@identity.PatternNodeId::from_string("mc_m5"),
      left=@pattern.PatternDoc::sequence(
        id=@identity.PatternNodeId::from_string("mc_lseq"),
        docs=[
          @pattern.PatternDoc::pure(
            id=@identity.PatternNodeId::from_string("mc_l1"),
            value=@pattern.ControlMap::empty(),
          ),
          @pattern.PatternDoc::pure(
            id=@identity.PatternNodeId::from_string("mc_l2"),
            value=@pattern.ControlMap::empty(),
          ),
        ],
      ),
      right=mc_ctrl_seq,
    )
    .lower()
    .pat()
  assert_true(mc_ok.repeats_every_cycle())
  let mc_steps = @scheduler.compile_steps(mc_ok, steps=2)
  assert_eq(mc_steps[0].bind(c => c.get(@control.Gain)), Some(0.25))
  assert_eq(mc_steps[1].bind(c => c.get(@control.Gain)), Some(0.75))
}
