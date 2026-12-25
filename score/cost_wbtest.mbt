///|
fn assert_query_cost_parity(
  expr : PatternExpr,
  widths : Array[Double],
  label~ : String,
) -> Unit raise {
  let doc = expr.to_doc()
  for width in widths {
    for from_cycle_start in [false, true] {
      let actual = expr.query_cost(width, from_cycle_start~)
      let expected = doc.query_cost(width, from_cycle_start~)
      if actual.events != expected.events ||
        actual.work != expected.work ||
        actual.depth != expected.depth ||
        actual.magnitude != expected.magnitude {
        fail(
          "\{label} (w=\{width}, start=\{from_cycle_start}): actual=(e=\{actual.events}, w=\{actual.work}, d=\{actual.depth}, m=\{actual.magnitude}), expected=(e=\{expected.events}, w=\{expected.work}, d=\{expected.depth}, m=\{expected.magnitude})",
        )
      }
    }
  }
}

///|
fn assert_cost_shares_parity(
  expr : PatternExpr,
  width : Double,
  label~ : String,
) -> Unit raise {
  let doc = expr.to_doc()
  for metric in [@pattern.QueryCostMetric::Events, Work, Depth, Magnitude] {
    let actual = expr.cost_shares(metric, width)
    let expected = doc.cost_shares(metric, width)
    // Normalize culprit keys: Reference compares by label, StackBranch by branch index.
    let norm = (items : ReadOnlyArray[(@pattern.CostCulprit, Double)]) => {
      let map : Map[String, Double] = Map([])
      for item in items {
        let key = match item.0 {
          Reference(_, label~) =>
            match label {
              Some(name) => "ref:\{name}"
              None => "ref:none"
            }
          StackBranch(_, index) => "branch:\{index}"
        }
        map[key] = map.get(key).unwrap_or(0.0) + item.1
      }
      map
    }
    let a = norm(actual)
    let e = norm(expected)
    if a != e {
      fail(
        "\{label} shares mismatch: actual len=\{a.length()}, expected len=\{e.length()}",
      )
    }
  }
}

///|
test "PatternExpr::query_cost and cost_shares match PatternDoc across combinators" {
  let widths = [0.0, 1.0 / 90.0, 0.25, 1.0, 4.0]
  let bd = play_expr("bd")
  let sd = play_expr("sd", pitch=64.0)
  let hh = play_expr("hh", pitch=72.0)
  let chord = PatternExpr(
    Chord(sound_by_name("ping"), ReadOnlyArray::from_array([60, 64, 67])),
  )
  let silence = PatternExpr(Combine(Silence))

  let seq = seq_expr([bd, sd, silence, hh])
  let weighted = PatternExpr(
    Combine(Weighted(@pattern.WeightedSlots([(bd, 2), (sd, 1), (hh, 3)]))),
  )
  let stacked = stack_expr([seq, chord, weighted])
  assert_query_cost_parity(bd, widths, label="play")
  assert_query_cost_parity(chord, widths, label="chord")
  assert_query_cost_parity(silence, widths, label="silence")
  assert_query_cost_parity(seq, widths, label="seq")
  assert_query_cost_parity(weighted, widths, label="weighted")
  assert_query_cost_parity(stacked, widths, label="stacked")
  assert_cost_shares_parity(stacked, 1.0 / 90.0, label="stacked")

  // Time transforms + rhythm + degrade + every + jux
  let fast_e = PatternExpr(Combine(Fast(seq, ts(3L, 2L))))
  let slow_e = PatternExpr(Combine(Slow(seq, ts(5L, 2L))))
  let rev_e = PatternExpr(Combine(Reverse(seq)))
  let iter_e = PatternExpr(Combine(Iter(seq, @time.CycleCount(4))))
  let loop_e = PatternExpr(
    Combine(LoopCycle(iter_e, @time.CycleLoop(1, cycles=@time.CycleCount(2)))),
  )
  let scramble_e = PatternExpr(
    Combine(
      Scramble(
        seq,
        @pattern.Scramble(8, probability=@pattern.Probability(0.6), seed=7),
      ),
    ),
  )
  let ply_e = PatternExpr(Combine(Ply(seq, @pattern.PlyCount(3))))
  let euclid_e = PatternExpr(
    Combine(Euclid(bd, @rhythm.Rhythm::euclid(pulses=5, steps=8, rotation=2))),
  )
  let deg_e = PatternExpr(
    Combine(Degrade(seq, @pattern.Probability(0.5), None)),
  )
  let every_e = PatternExpr(Combine(Every(seq, fast_e, @time.CycleCount(3))))
  let jux_e = PatternExpr(Jux(seq, rev_e))

  for
    pair in [
      ("fast", fast_e),
      ("slow", slow_e),
      ("rev", rev_e),
      ("iter", iter_e),
      ("loop", loop_e),
      ("scramble", scramble_e),
      ("ply", ply_e),
      ("euclid", euclid_e),
      ("degrade", deg_e),
      ("every", every_e),
      ("jux", jux_e),
    ] {
    assert_query_cost_parity(pair.1, widths, label=pair.0)
  }

  // Controls (SetControl, ModulateControl value & signal), Instruments (const & pattern), Slice
  let set_ctrl = PatternExpr(SetControl(seq, Common(Gain), 0.7))
  let mod_ctrl = PatternExpr(
    ModulateControl(
      set_ctrl,
      Combine(
        Sequence([
          Leaf(Value(0.5)),
          Leaf(Signal(Sine, low=200.0, high=2000.0, rate=ts(2L, 1L))),
        ]),
      ),
      Common(LowpassCutoff),
    ),
  )
  let inst_const = PatternExpr(Instruments(seq, Leaf(sound_by_name("cp"))))
  let inst_pat = PatternExpr(
    Instruments(
      seq,
      Combine(Sequence([Leaf(sound_by_name("bd")), Leaf(sound_by_name("cp"))])),
    ),
  )
  let sliced = PatternExpr(
    Slice(bd, Combine(Sequence([Leaf(0), Leaf(2), Leaf(1), Leaf(3)])), 4),
  )

  for
    pair in [
      ("set_ctrl", set_ctrl),
      ("mod_ctrl", mod_ctrl),
      ("inst_const", inst_const),
      ("inst_pat", inst_pat),
      ("sliced", sliced),
    ] {
    assert_query_cost_parity(pair.1, widths, label=pair.0)
  }

  // Named references + delegatable stack wrapper
  let ref_a = PatternExpr(
    Reference(
      @identity.PatternNodeId::from_string("ref-a"),
      fast_e,
      label=Some("drums"),
    ),
  )
  let ref_b = PatternExpr(
    Reference(
      @identity.PatternNodeId::from_string("ref-b"),
      mod_ctrl,
      label=Some("bass"),
    ),
  )
  let mix = PatternExpr(
    Reference(
      @identity.PatternNodeId::from_string("ref-mix"),
      PatternExpr(SetControl(stack_expr([ref_a, ref_b]), Common(Gain), 0.8)),
      label=Some("mix"),
    ),
  )
  assert_query_cost_parity(mix, widths, label="mix_refs")
  assert_cost_shares_parity(mix, 1.0 / 90.0, label="mix_refs")
}

///|
test "PatternExpr::query_cost and cost_shares fold single-element Stack in expr, voices, and controls" {
  let bd = PatternExpr(Play(@sound.Note(@sound.default_sound)))
  let ref_id = @identity.PatternNodeId::from_string("single_stack_ref")
  let wrapped_expr = PatternExpr(Combine(Stack([bd])))
  let wrapped_ref = PatternExpr(
    Combine(Stack([PatternExpr(Reference(ref_id, bd, label=Some("a")))])),
  )
  let wrapped_voice = PatternExpr(
    Instruments(bd, Combine(Stack([Leaf(@sound.default_sound)]))),
  )
  let wrapped_ctrl = PatternExpr(
    ModulateControl(
      bd,
      Combine(
        Stack([
          Leaf(
            Signal(Sine, low=200.0, high=900.0, rate=@pattern.TimeScale::unit()),
          ),
        ]),
      ),
      Common(Gain),
    ),
  )
  for
    pair in [
      ("wrapped_expr", wrapped_expr),
      ("wrapped_ref", wrapped_ref),
      ("wrapped_voice", wrapped_voice),
      ("wrapped_ctrl", wrapped_ctrl),
    ] {
    assert_query_cost_parity(pair.1, [0.0, 0.125, 1.0], label=pair.0)
    assert_cost_shares_parity(pair.1, 0.125, label=pair.0)
    assert_cost_shares_parity(pair.1, 1.0, label=pair.0)
  }
}
