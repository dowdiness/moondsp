///|
fn collect_heard_names(expr : PatternExpr) -> Array[String] {
  let names : Array[String] = []
  expr.each_heard_sample(sound => names.push(sound.name()))
  names
}

///|
test "each_heard_sample: gate multiplication, hold override, and downstream transforms" {
  let catalog = @palette.Catalog::standard()
  let burst = catalog.find("burst").unwrap()
  let ping = catalog.find("ping").unwrap()
  let play_burst = PatternExpr(Play(@palette.Note(burst)))
  let play_ping = PatternExpr(Play(@palette.Note(ping)))

  // gate(0) * gate(1) == 0 -> pruned
  let regated = PatternExpr(
    Control(
      PatternExpr(Control(play_burst, Common(GateRatio), Leaf(Value(0.0)))),
      Common(GateRatio),
      Leaf(Value(1.0)),
    ),
  )
  assert_eq(collect_heard_names(regated), [])

  // gate(0) + hold("~ 0.2") under ply(2) -> heard at t = 0.5
  let hold_tree : PatternTree[ControlInput] = Combine(
    Sequence(ReadOnlyArray::from_array([Combine(Silence), Leaf(Value(0.2))])),
  )
  let gated_held = PatternExpr(
    Control(
      PatternExpr(Control(play_burst, Common(GateRatio), Leaf(Value(0.0)))),
      Common(Hold),
      hold_tree,
    ),
  )
  let ply2 = PatternExpr(Combine(Ply(gated_held, @pattern.PlyCount(2))))
  assert_eq(collect_heard_names(ply2), ["burst"])

  // Ramp(0, 0) closes gate; Ramp(0, 1) leaves gate open
  let closed_ramp = PatternExpr(
    Control(
      play_ping,
      Common(GateRatio),
      Leaf(Signal(Ramp, low=0.0, high=0.0, rate=@pattern.TimeScale::unit())),
    ),
  )
  assert_eq(collect_heard_names(closed_ramp), [])
  let open_ramp = PatternExpr(
    Control(
      play_ping,
      Common(GateRatio),
      Leaf(Signal(Ramp, low=0.0, high=1.0, rate=@pattern.TimeScale::unit())),
    ),
  )
  assert_eq(collect_heard_names(open_ramp), ["ping"])
}

///|
test "each_heard_sample_at: reports earliest audible offset across voices and muted branches" {
  let catalog = @palette.Catalog::standard()
  let ping = catalog.find("ping").unwrap()
  let burst = catalog.find("burst").unwrap()
  let muted_early = PatternExpr(
    Control(
      PatternExpr(Play(@palette.Note(ping))),
      Common(GateRatio),
      Leaf(Value(0.0)),
    ),
  )
  let late_ping = PatternExpr(Play(@palette.Note(ping)))
  let early_burst = PatternExpr(Play(@palette.Note(burst)))
  let root = PatternExpr(
    Combine(
      Stack(ReadOnlyArray::from_array([muted_early, late_ping, early_burst])),
    ),
  )
  let pos_map : Map[PatternExpr, Int32] = Map([
    (muted_early, 5),
    (late_ping, 40),
    (early_burst, 12),
  ])
  let earliest : Map[String, Int32] = Map([])
  root.each_heard_sample_at(
    expr_pos=e => pos_map.get(e).unwrap_or(999),
    voice_pos=_ => [],
    (sound, pos) => earliest[sound.name()] = pos,
  )
  assert_eq(earliest.get("ping"), Some(40))
  assert_eq(earliest.get("burst"), Some(12))
}

///|
test "each_heard_sample: sound upper bound against ScoreVM over 8 cycles" {
  let catalog = @palette.Catalog::standard()
  let samples = [
    catalog.find("bd").unwrap(),
    catalog.find("sd").unwrap(),
    catalog.find("hh").unwrap(),
    catalog.find("ping").unwrap(),
    catalog.find("burst").unwrap(),
  ]
  let seq = PatternExpr(
    Combine(
      Sequence(
        ReadOnlyArray::from_array([
          PatternExpr(Play(@palette.Note(samples[0]))),
          PatternExpr(
            Control(
              PatternExpr(Play(@palette.Note(samples[1]))),
              Common(GateRatio),
              Leaf(Value(0.0)),
            ),
          ),
          PatternExpr(
            Combine(
              Degrade(
                PatternExpr(Play(@palette.Note(samples[2]))),
                @pattern.Probability(0.5),
                None,
              ),
            ),
          ),
        ]),
      ),
    ),
  )
  let overlay = PatternExpr(
    Instruments(
      seq,
      Combine(
        Sequence(
          ReadOnlyArray::from_array([
            Leaf(samples[3]),
            Combine(Degrade(Leaf(samples[4]), @pattern.Probability(0.5), None)),
          ]),
        ),
      ),
    ),
  )
  let prog = ScoreProgram::compile_expr(overlay)
  let vm = ScoreVM()
  let events = vm.events(prog, during=span_cycles(0, 8))
  let required = collect_heard_names(overlay)
  for ev in events {
    let sound = ev.value.note.sound
    if sound.kind is Sample {
      assert_true(
        required.contains(sound.name()),
        msg="ScoreVM played \{sound.name()} not in each_heard_sample",
      )
    }
  }
  assert_true(!required.contains("sd"))
}
