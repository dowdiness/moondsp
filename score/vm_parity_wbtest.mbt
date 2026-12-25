///|
fn assert_controls_parity(
  actual : @pattern.ControlMap,
  expected : @pattern.ControlMap,
  label : String,
) -> Unit raise {
  let act_entries = actual.entries()
  let exp_entries = expected.entries()
  if act_entries.length() != exp_entries.length() {
    fail(
      "\{label}: control count mismatch: actual=\{act_entries.length()}, expected=\{exp_entries.length()}",
    )
  }
  for pair in exp_entries {
    let (key, exp_val) = pair
    match actual.get(key) {
      None => fail("\{label}: missing control \{key} (expected \{exp_val})")
      Some(act_val) => {
        let diff = (act_val - exp_val).abs()
        if diff > 1.0e-12 {
          fail(
            "\{label}: control \{key} mismatch: actual=\{act_val}, expected=\{exp_val}",
          )
        }
      }
    }
  }
}

///|
fn assert_vm_parity(
  expr : PatternExpr,
  span : @time.Span,
  label~ : String = "parity",
) -> Unit raise {
  let expected = expr.to_snapshot().query(span)
  let prog = ScoreProgram::compile_expr(expr)
  let vm = ScoreVM()
  let actual = vm.events(prog, during=span)
  if actual.length() != expected.length() {
    fail(
      "\{label}: event count mismatch: actual=\{actual.length()}, expected=\{expected.length()}",
    )
  }
  for i in 0..<expected.length() {
    let act = actual[i]
    let exp = expected[i].event()
    let exp_whole = match exp.whole {
      Some(w) => w
      None => fail("\{label}[\{i}]: expected whole=Some, got None")
    }
    if act.whole != exp_whole {
      fail(
        "\{label}[\{i}]: whole mismatch: actual=\{act.whole}, expected=\{exp_whole}",
      )
    }
    if act.part != exp.part {
      fail(
        "\{label}[\{i}]: part mismatch: actual=\{act.part}, expected=\{exp.part}",
      )
    }
    if act.value.note != exp.value.note {
      fail(
        "\{label}[\{i}]: note mismatch: actual=\{act.value.note.sound.name()}@\{act.value.note.pitch}, expected=\{exp.value.note.sound.name()}@\{exp.value.note.pitch}",
      )
    }
    assert_controls_parity(
      act.value.controls,
      exp.value.controls,
      "\{label}[\{i}]",
    )
  }
}

///|
fn span_cycles(a : Int32, b : Int32) -> @time.Span {
  @time.Span::cycles(a, b)
}

///|
fn span_rat(an : Int64, ad : Int64, bn : Int64, bd : Int64) -> @time.Span raise {
  @time.Span(@time.Rational::checked(an, ad), @time.Rational::checked(bn, bd))
}

///|
fn ts(n : Int64, d : Int64) -> @pattern.TimeScale raise {
  @pattern.TimeScale(@time.Rational::checked(n, d))
}

///|
fn sound_by_name(name : String) -> @sound.Sound raise {
  match sound(name).expr().kind {
    Play(n) => n.sound
    _ => fail("unexpected")
  }
}

///|
fn play_expr(name : String, pitch~ : Double = 60.0) -> PatternExpr raise {
  sound(name, pitch~).expr()
}

///|
fn seq_expr(items : Array[PatternExpr]) -> PatternExpr {
  PatternExpr(Combine(Sequence(ReadOnlyArray::from_array(items))))
}

///|
fn stack_expr(items : Array[PatternExpr]) -> PatternExpr {
  PatternExpr(Combine(Stack(ReadOnlyArray::from_array(items))))
}

///|
test "ScoreVM parity: Play, Chord, Silence, Sequence, Stack, Weighted" {
  let s02 = span_cycles(0, 2)
  let s_frac = span_rat(1L, 3L, 5L, 3L)

  let kick = play_expr("bd")
  let snare = play_expr("sd", pitch=64.0)
  let hat = play_expr("hh", pitch=72.0)
  let chord = PatternExpr(
    Chord(sound_by_name("ping"), ReadOnlyArray::from_array([60, 64, 67])),
  )
  let silence = PatternExpr(Combine(Silence))

  assert_vm_parity(kick, s02, label="play")
  assert_vm_parity(chord, s02, label="chord")
  assert_vm_parity(silence, s02, label="silence")

  let seq = seq_expr([kick, snare, silence, hat])
  assert_vm_parity(seq, s02, label="seq")
  assert_vm_parity(seq, s_frac, label="seq_frac")

  let stacked = stack_expr([seq, chord])
  assert_vm_parity(stacked, s02, label="stack")
  assert_vm_parity(stacked, s_frac, label="stack_frac")

  let weighted = PatternExpr(
    Combine(Weighted(@pattern.WeightedSlots([(kick, 2), (snare, 1), (hat, 3)]))),
  )
  assert_vm_parity(weighted, s02, label="weighted")
  assert_vm_parity(weighted, s_frac, label="weighted_frac")
}

///|
test "ScoreVM parity: Fast, Slow, Reverse, Iter, LoopCycle, Scramble, Ply, Euclid, Every" {
  let s04 = span_cycles(0, 4)
  let s_frac = span_rat(1L, 4L, 11L, 4L)
  let base = seq_expr([
    play_expr("bd", pitch=60.0),
    play_expr("sd", pitch=62.0),
    play_expr("hh", pitch=64.0),
    play_expr("cp", pitch=67.0),
  ])

  let fast_e = PatternExpr(Combine(Fast(base, ts(3L, 2L))))
  assert_vm_parity(fast_e, s04, label="fast_3_2")
  assert_vm_parity(fast_e, s_frac, label="fast_3_2_frac")

  let slow_e = PatternExpr(Combine(Slow(base, ts(5L, 2L))))
  assert_vm_parity(slow_e, s04, label="slow_5_2")
  assert_vm_parity(slow_e, s_frac, label="slow_5_2_frac")

  let rev_e = PatternExpr(Combine(Reverse(base)))
  assert_vm_parity(rev_e, s04, label="reverse")
  assert_vm_parity(rev_e, s_frac, label="reverse_frac")

  let nested_rev = PatternExpr(
    Combine(Reverse(PatternExpr(Combine(Fast(rev_e, ts(2L, 1L)))))),
  )
  assert_vm_parity(nested_rev, s_frac, label="nested_reverse_fast")

  let iter_e = PatternExpr(Combine(Iter(base, @time.CycleCount(4))))
  assert_vm_parity(iter_e, s04, label="iter_4")
  assert_vm_parity(iter_e, s_frac, label="iter_4_frac")

  let loop_e = PatternExpr(
    Combine(LoopCycle(iter_e, @time.CycleLoop(1, cycles=@time.CycleCount(2)))),
  )
  assert_vm_parity(loop_e, s04, label="loop_cycle")
  assert_vm_parity(loop_e, span_cycles(-1, 3), label="loop_cycle_neg")

  let scramble_e = PatternExpr(
    Combine(
      Scramble(
        base,
        @pattern.Scramble(4, probability=@pattern.Probability(0.6), seed=12345),
      ),
    ),
  )
  assert_vm_parity(scramble_e, s04, label="scramble")
  assert_vm_parity(scramble_e, s_frac, label="scramble_frac")

  let ply_e = PatternExpr(Combine(Ply(base, @pattern.PlyCount(3))))
  assert_vm_parity(ply_e, span_cycles(0, 2), label="ply_3")
  assert_vm_parity(
    PatternExpr(Combine(Reverse(ply_e))),
    s_frac,
    label="reverse_ply_3",
  )

  let euclid_e = PatternExpr(
    Combine(
      Euclid(
        play_expr("bd"),
        @rhythm.Rhythm::euclid(pulses=5, steps=8, rotation=2),
      ),
    ),
  )
  assert_vm_parity(euclid_e, span_cycles(0, 2), label="euclid_5_8_2")
  assert_vm_parity(euclid_e, s_frac, label="euclid_5_8_2_frac")

  let every_e = PatternExpr(Combine(Every(base, rev_e, @time.CycleCount(3))))
  assert_vm_parity(every_e, span_cycles(0, 6), label="every_3")
  assert_vm_parity(every_e, s_frac, label="every_3_frac")
}

///|
test "ScoreVM parity: Degrade exact ContentSeed matching across combinators" {
  let s04 = span_cycles(0, 4)
  let base = seq_expr([
    play_expr("bd", pitch=60.0),
    play_expr("sd", pitch=62.0),
    play_expr("hh", pitch=64.0),
  ])
  let p = @pattern.Probability(0.5)

  // Default seed (derived from ContentSeed)
  let deg_default = PatternExpr(Combine(Degrade(base, p, None)))
  assert_vm_parity(deg_default, s04, label="degrade_default")

  // Explicit step seed
  let deg_step = PatternExpr(Combine(Degrade(base, p, Some(7))))
  assert_vm_parity(deg_step, s04, label="degrade_step_7")

  // Degrade after Euclid + Fast + Reverse + Ply
  let euclid = PatternExpr(
    Combine(
      Euclid(
        play_expr("hh"),
        @rhythm.Rhythm::euclid(pulses=3, steps=8, rotation=1),
      ),
    ),
  )
  let complex_deg = PatternExpr(
    Combine(
      Degrade(
        PatternExpr(
          Combine(
            Reverse(
              PatternExpr(
                Combine(
                  Ply(
                    PatternExpr(Combine(Fast(euclid, ts(2L, 1L)))),
                    @pattern.PlyCount(2),
                  ),
                ),
              ),
            ),
          ),
        ),
        p,
        None,
      ),
    ),
  )
  assert_vm_parity(complex_deg, span_cycles(0, 3), label="degrade_complex")

  // Nested degrades
  let nested_deg = PatternExpr(
    Combine(
      Degrade(
        PatternExpr(Combine(Degrade(base, @pattern.Probability(0.3), Some(1)))),
        @pattern.Probability(0.4),
        Some(2),
      ),
    ),
  )
  assert_vm_parity(nested_deg, s04, label="degrade_nested")
}

///|
test "ScoreVM parity: Jux, Instruments, Slice" {
  let s02 = span_cycles(0, 2)
  let s_frac = span_rat(1L, 6L, 11L, 6L)

  let base = seq_expr([
    play_expr("bd", pitch=60.0),
    play_expr("sd", pitch=64.0),
    play_expr("hh", pitch=67.0),
  ])

  // Jux: base pan(-1.0) + changed pan(1.0)
  let jux_e = PatternExpr(Jux(base, PatternExpr(Combine(Reverse(base)))))
  assert_vm_parity(jux_e, s02, label="jux")
  assert_vm_parity(jux_e, s_frac, label="jux_frac")

  // Jux with inner pan (outer jux pan must override inner pan)
  let inner_pan = PatternExpr(SetControl(base, Common(Pan), 0.25))
  let jux_override = PatternExpr(
    Jux(inner_pan, PatternExpr(Combine(Fast(inner_pan, ts(2L, 1L))))),
  )
  assert_vm_parity(jux_override, s02, label="jux_pan_override")

  // Instruments with sequence + Silence fallback
  let voices : PatternTree[@sound.Sound] = Combine(
    Sequence(
      ReadOnlyArray::from_array([
        Leaf(sound_by_name("ping")),
        Combine(Silence),
        Leaf(sound_by_name("ping")),
      ]),
    ),
  )
  let inst_e = PatternExpr(Instruments(base, voices))
  assert_vm_parity(inst_e, s02, label="instruments_fallback")
  assert_vm_parity(
    PatternExpr(Combine(Reverse(inst_e))),
    s02,
    label="reverse_instruments",
  )

  // Nested Instruments (outer wins when present, falls back to inner)
  let outer_voices : PatternTree[@sound.Sound] = Combine(
    Sequence(
      ReadOnlyArray::from_array([Leaf(sound_by_name("cp")), Combine(Silence)]),
    ),
  )
  let nested_inst = PatternExpr(Instruments(inst_e, outer_voices))
  assert_vm_parity(nested_inst, s02, label="instruments_nested")

  // Slice: indices drive timing, body provides sound/pitch/controls
  let slice_body = PatternExpr(
    SetControl(
      PatternExpr(SetControl(play_expr("bd", pitch=60.0), Common(Gain), 0.8)),
      Common(LowpassCutoff),
      1200.0,
    ),
  )
  let slice_indices : PatternTree[Int32] = Combine(
    Sequence(ReadOnlyArray::from_array([Leaf(0), Leaf(2), Leaf(3), Leaf(1)])),
  )
  let slice_e = PatternExpr(
    SetControl(
      PatternExpr(Slice(slice_body, slice_indices, 4)),
      Common(Gain),
      0.5,
    ),
  )
  assert_vm_parity(slice_e, s02, label="slice_4")
  assert_vm_parity(slice_e, s_frac, label="slice_4_frac")

  // Slice wrapping Instruments
  let slice_of_inst = PatternExpr(Slice(inst_e, slice_indices, 4))
  assert_vm_parity(slice_of_inst, s02, label="slice_of_instruments")
}

///|
test "ScoreVM parity: SetControl and ModulateControl (all 7 SignalShapes + discrete + nesting)" {
  let s02 = span_cycles(0, 2)
  let base = seq_expr([
    play_expr("ping", pitch=60.0),
    play_expr("ping", pitch=64.0),
    play_expr("ping", pitch=67.0),
    play_expr("ping", pitch=72.0),
  ])

  // Static Override + Multiply nesting
  let nested_ctrl = PatternExpr(
    SetControl(
      PatternExpr(
        SetControl(
          PatternExpr(
            SetControl(
              PatternExpr(SetControl(base, Common(Gain), 0.5)),
              Common(LowpassCutoff),
              800.0,
            ),
          ),
          Common(Gain),
          0.4,
        ),
      ),
      Common(LowpassCutoff),
      2000.0,
    ),
  )
  assert_vm_parity(nested_ctrl, s02, label="set_ctrl_nesting")

  // All 7 SignalShapes at non-unit rate, both forward and reversed
  for shape in SignalShape::all() {
    let mod_e = PatternExpr(
      ModulateControl(
        base,
        Leaf(Signal(shape, low=200.0, high=2200.0, rate=ts(3L, 2L))),
        Common(LowpassCutoff),
      ),
    )
    assert_vm_parity(mod_e, s02, label="signal_\{shape.name()}")
    assert_vm_parity(
      PatternExpr(Combine(Reverse(mod_e))),
      s02,
      label="signal_rev_\{shape.name()}",
    )
  }

  // Discrete PatternTree[ControlInput] on Multiply (Gain) and Override (Pan)
  let disc_gain : PatternTree[ControlInput] = Combine(
    Sequence(ReadOnlyArray::from_array([Leaf(Value(0.25)), Leaf(Value(0.75))])),
  )
  let disc_pan : PatternTree[ControlInput] = Combine(
    Sequence(
      ReadOnlyArray::from_array([
        Leaf(Value(-0.5)),
        Combine(Silence),
        Leaf(Value(0.5)),
      ]),
    ),
  )
  let multi_ctrl = PatternExpr(
    ModulateControl(
      PatternExpr(
        ModulateControl(
          PatternExpr(SetControl(base, Common(Gain), 0.8)),
          disc_gain,
          Common(Gain),
        ),
      ),
      disc_pan,
      Common(Pan),
    ),
  )
  assert_vm_parity(multi_ctrl, s02, label="discrete_ctrl_layers")

  // Static Gain + Continuous Signal Gain (must multiply!)
  let mixed_mul = PatternExpr(
    ModulateControl(
      PatternExpr(SetControl(base, Common(Gain), 0.5)),
      Leaf(Signal(Sine, low=0.2, high=1.0, rate=ts(1L, 1L))),
      Common(Gain),
    ),
  )
  assert_vm_parity(mixed_mul, s02, label="mixed_static_and_signal_gain")

  // Outer Static Cutoff overrides Inner Continuous Signal Cutoff
  let outer_static_inner_sig = PatternExpr(
    SetControl(
      PatternExpr(
        ModulateControl(
          base,
          Leaf(Signal(Saw, low=200.0, high=2000.0, rate=ts(1L, 1L))),
          Common(LowpassCutoff),
        ),
      ),
      Common(LowpassCutoff),
      1000.0,
    ),
  )
  assert_vm_parity(
    outer_static_inner_sig,
    s02,
    label="outer_static_overrides_inner_signal",
  )

  // Outer Continuous Signal Cutoff overrides Inner Static Cutoff
  let outer_sig_inner_static = PatternExpr(
    ModulateControl(
      PatternExpr(SetControl(base, Common(LowpassCutoff), 1000.0)),
      Leaf(Signal(Saw, low=200.0, high=2000.0, rate=ts(1L, 1L))),
      Common(LowpassCutoff),
    ),
  )
  assert_vm_parity(
    outer_sig_inner_static,
    s02,
    label="outer_signal_overrides_inner_static",
  )
}

///|
test "ScoreVM: SourceAnchors, Reference, and Song placement" {
  let epoch = @identity.SourceEpoch::SourceEpoch(1L)
  let atom = @identity.SourceAtomId::SourceAtomId(epoch, 10L)
  let signal_atom = @identity.SourceAtomId::SourceAtomId(epoch, 20L)
  let def_id = @identity.DefinitionId::DefinitionId(epoch, 40L)
  let ref_id = @identity.ReferenceId::ReferenceId(epoch, 50L)
  let bind_id = @identity.ReferenceBindingId::ReferenceBindingId(epoch, 60L)

  let chord = PatternExpr(
    Chord(@sound.default_sound, ReadOnlyArray::from_array([60, 64, 67])),
  )
  let ref_site = @identity.PatternNodeId::from_string("ref:lead:0")
  let ref_expr = PatternExpr(Reference(ref_site, chord, label=Some("lead")))
  let modulated = PatternExpr(
    ModulateControl(
      ref_expr,
      Leaf(Signal(Sine, low=-1.0, high=1.0, rate=@pattern.TimeScale::unit())),
      Common(Pan),
    ),
  )

  let anchors = SourceAnchors()
  anchors.attach_atom(chord, atom)
  anchors.attach_binding(
    ref_expr,
    ReferenceBinding(definition_id=def_id, reference=ref_id, binding=bind_id),
  )
  anchors.attach_signal(modulated, signal_atom)

  let prog = ScoreProgram::compile_expr(modulated, anchors~)
  let vm = ScoreVM()
  let events = vm.events(prog, during=span_cycles(0, 1))
  assert_eq(events.length(), 3)
  for ev in events {
    assert_eq(ev.atom, Some(atom))
    assert_eq(ev.references.length(), 1)
    assert_eq(ev.references[0].node_id, ref_site)
    assert_eq(ev.references[0].label, Some("lead"))
    assert_true(ev.references[0].binding is Some(_))
  }
  assert_eq(prog.buses.length(), 1)
  assert_eq(prog.buses[0].source, Some(signal_atom))

  // Song placement (2 sections with rate, repeating)
  let sec_a = play_expr("bd")
  let sec_b = seq_expr([play_expr("sd"), play_expr("hh")])
  let song_prog = ScoreProgram::compile_song(
    [
      SongSection::from_expr(
        start=@time.Rational::zero(),
        end=@time.Rational::from_int(2),
        rate=ts(1L, 1L),
        root=sec_a,
      ),
      SongSection::from_expr(
        start=@time.Rational::from_int(2),
        end=@time.Rational::from_int(4),
        rate=ts(2L, 1L),
        root=sec_b,
      ),
    ],
    duration=@time.Rational::from_int(4),
    repeat=true,
  )
  let song_events = vm.events(song_prog, during=span_cycles(0, 6))
  // [0,2): 2 bd; [2,4): 2 cycles * rate 2 * 2 notes = 8 events; [4,6): repeated 2 bd => 12 events
  assert_eq(song_events.length(), 12)
  assert_eq(song_events[0].whole, span_cycles(0, 1))
  assert_eq(song_events[10].whole, span_cycles(4, 5))
  assert_eq(song_events[11].whole, span_cycles(5, 6))
}

///|
test "ScoreVM: compile-time budget verification and static_cost_per_cycle" {
  // Exceeding MAX_VM_DEGRADE_DEPTH (8) must fail at compile time
  let mut expr = play_expr("bd")
  let p = @pattern.Probability(0.5)
  for i in 0..<=MAX_VM_DEGRADE_DEPTH {
    expr = PatternExpr(Combine(Degrade(expr, p, Some(i))))
  }
  let mut got_err : VmCompileError? = None
  ignore(ScoreProgram::compile_expr(expr)) catch {
    err => got_err = Some(err)
  }
  assert_eq(got_err, Some(DegradeDepthExceeded(MAX_VM_DEGRADE_DEPTH + 1)))

  // static_cost_per_cycle reflects Fast / Sequence / Stack multipliers
  let cost_expr = PatternExpr(
    Combine(
      Fast(
        stack_expr([
          seq_expr([play_expr("bd"), play_expr("sd")]),
          play_expr("hh"),
        ]),
        ts(2L, 1L),
      ),
    ),
  )
  let prog = ScoreProgram::compile_expr(cost_expr)
  assert_eq(prog.static_cost_per_cycle, 6)
}

///|
test "ScoreVM parity: Slice wrapped by outer Instruments and discrete ModulateControl" {
  let s02 = span_cycles(0, 2)
  let body = PatternExpr(
    SetControl(play_expr("bd", pitch=60.0), Common(Gain), 0.8),
  )
  let indices : PatternTree[Int32] = Combine(
    Sequence(ReadOnlyArray::from_array([Leaf(0), Leaf(1), Leaf(2), Leaf(3)])),
  )
  let sliced = PatternExpr(Slice(body, indices, 4))

  // Outer Instruments wrapping Slice (including Silence fallback)
  let outer_voices : PatternTree[@sound.Sound] = Combine(
    Sequence(
      ReadOnlyArray::from_array([Leaf(sound_by_name("cp")), Combine(Silence)]),
    ),
  )
  let inst_slice = PatternExpr(Instruments(sliced, outer_voices))
  assert_vm_parity(inst_slice, s02, label="outer_instruments_over_slice")

  // Outer discrete ModulateControl (Multiply Gain + Override Pan) wrapping Slice
  let disc_gain : PatternTree[ControlInput] = Combine(
    Sequence(ReadOnlyArray::from_array([Leaf(Value(0.5)), Leaf(Value(0.25))])),
  )
  let disc_pan : PatternTree[ControlInput] = Combine(
    Sequence(ReadOnlyArray::from_array([Leaf(Value(-0.75)), Leaf(Value(0.75))])),
  )
  let mod_slice = PatternExpr(
    ModulateControl(
      PatternExpr(ModulateControl(inst_slice, disc_gain, Common(Gain))),
      disc_pan,
      Common(Pan),
    ),
  )
  assert_vm_parity(mod_slice, s02, label="outer_discrete_ctrl_over_slice")

  // Inner stacked voices inside Slice body (multi-voice fanout in point mode)
  let stacked_voices : PatternTree[@sound.Sound] = Combine(
    Stack(
      ReadOnlyArray::from_array([
        Leaf(sound_by_name("ping")),
        Leaf(sound_by_name("cp")),
      ]),
    ),
  )
  let slice_stacked_inner = PatternExpr(
    Slice(PatternExpr(Instruments(body, stacked_voices)), indices, 4),
  )
  assert_vm_parity(
    slice_stacked_inner,
    span_cycles(0, 1),
    label="slice_of_stacked_instruments",
  )
}

///|
test "ScoreVM: EventBuffer reports truncation instead of silently dropping events" {
  let seq = seq_expr([
    play_expr("bd"),
    play_expr("sd"),
    play_expr("hh"),
    play_expr("cp"),
  ])
  let prog = ScoreProgram::compile_expr(seq)
  let vm = ScoreVM()

  let small = EventBuffer(capacity=2)
  vm.query(prog, during=span_cycles(0, 1), into=small)
  assert_eq(small.length(), 2)
  assert_eq(small.capacity(), 2)
  assert_true(small.is_truncated())

  let enough = EventBuffer(capacity=8)
  vm.query(prog, during=span_cycles(0, 1), into=enough)
  assert_eq(enough.length(), 4)
  assert_false(enough.is_truncated())
}

///|
test "ScoreVM: multi-cycle query and high Fast stay within O(depth) stack" {
  // Fast(32) over a 4-step Sequence queried over 8 cycles produces 1024 events
  // across 256 inner cycles (> MAX_VM_FRAMES = 128) without stack overflow.
  let fast_seq = PatternExpr(
    Combine(
      Fast(
        seq_expr([
          play_expr("bd"),
          play_expr("sd"),
          play_expr("hh"),
          play_expr("cp"),
        ]),
        ts(32L, 1L),
      ),
    ),
  )
  let prog = ScoreProgram::compile_expr(fast_seq)
  let vm = ScoreVM()
  let buf = EventBuffer(capacity=1024)
  vm.query(prog, during=span_cycles(0, 8), into=buf)
  assert_eq(buf.length(), 1024)
  assert_false(buf.is_truncated())

  // query_events auto-grows beyond default capacity (256) without silent drop.
  let events = vm.events(prog, during=span_cycles(0, 8))
  assert_eq(events.length(), 1024)
  assert_vm_parity(fast_seq, span_cycles(0, 2), label="high_fast_multi_cycle")
}

///|
test "ScoreVM: Degrade inside discrete ModulateControl respects survival" {
  let base = seq_expr([
    play_expr("bd"),
    play_expr("sd"),
    play_expr("hh"),
    play_expr("cp"),
  ])
  let vals : PatternTree[ControlInput] = Combine(
    Sequence(
      ReadOnlyArray::from_array([
        Leaf(Value(0.25)),
        Leaf(Value(0.5)),
        Leaf(Value(0.75)),
        Leaf(Value(0.9)),
      ]),
    ),
  )
  let vm = ScoreVM()
  let span = span_cycles(0, 4)

  // p = 0.0 -> all 16 events receive modulated Gain
  let p0 = ScoreProgram::compile_expr(
    PatternExpr(
      ModulateControl(
        base,
        Combine(Degrade(vals, @pattern.Probability(0.0), Some(0))),
        Common(Gain),
      ),
    ),
  )
  let ev0 = vm.events(p0, during=span)
  assert_eq(ev0.length(), 16)
  for ev in ev0 {
    assert_true(ev.value.controls.get(Gain) is Some(_))
  }

  // p = 1.0 -> all 16 events have Gain dropped
  let p1 = ScoreProgram::compile_expr(
    PatternExpr(
      ModulateControl(
        base,
        Combine(Degrade(vals, @pattern.Probability(1.0), Some(0))),
        Common(Gain),
      ),
    ),
  )
  let ev1 = vm.events(p1, during=span)
  assert_eq(ev1.length(), 16)
  for ev in ev1 {
    assert_eq(ev.value.controls.get(Gain), None)
  }

  // p = 0.5 -> strictly partial survival
  let p5 = ScoreProgram::compile_expr(
    PatternExpr(
      ModulateControl(
        base,
        Combine(Degrade(vals, @pattern.Probability(0.5), Some(0))),
        Common(Gain),
      ),
    ),
  )
  let ev5 = vm.events(p5, during=span)
  let mut with_gain = 0
  for ev in ev5 {
    if ev.value.controls.get(Gain) is Some(_) {
      with_gain += 1
    }
  }
  assert_true(with_gain > 0 && with_gain < 16)
}

///|
test "ScoreVM parity: nested Slice respects inner index silence" {
  let body = play_expr("bd", pitch=60.0)
  let inner_idx : PatternTree[Int32] = Combine(
    Sequence(ReadOnlyArray::from_array([Leaf(0), Combine(Silence)])),
  )
  let outer_idx : PatternTree[Int32] = Combine(
    Sequence(ReadOnlyArray::from_array([Leaf(0), Leaf(1), Leaf(2), Leaf(3)])),
  )
  let nested = PatternExpr(
    Slice(PatternExpr(Slice(body, inner_idx, 2)), outer_idx, 4),
  )
  assert_vm_parity(nested, span_cycles(0, 2), label="nested_slice_with_silence")
}

///|
/// Deterministic PRNG for randomized PatternExpr parity testing.
priv struct ParityRng {
  mut state : UInt64
}

///|
fn ParityRng::next_u64(self : ParityRng) -> UInt64 {
  let mut x = self.state
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  self.state = x
  x
}

///|
fn ParityRng::next_int(self : ParityRng, bound : Int32) -> Int32 {
  (self.next_u64() % bound.to_uint64()).to_int()
}

///|
fn rand_sound(rng : ParityRng) -> @sound.Sound raise {
  let names = ["bd", "sd", "hh", "cp", "ping"]
  sound_by_name(names[rng.next_int(names.length())])
}

///|
fn rand_signal_shape(rng : ParityRng) -> SignalShape {
  match rng.next_int(5) {
    0 => Sine
    1 => Saw
    2 => Triangle
    3 => Square
    _ => Ramp
  }
}

///|
fn rand_ctrl_tree(
  rng : ParityRng,
  depth : Int32,
) -> PatternTree[ControlInput] raise {
  if depth <= 0 || rng.next_int(3) == 0 {
    if rng.next_int(3) == 0 {
      let rate = match rng.next_int(3) {
        0 => ts(1L, 1L)
        1 => ts(2L, 1L)
        _ => ts(1L, 2L)
      }
      Leaf(Signal(rand_signal_shape(rng), low=0.1, high=0.9, rate~))
    } else {
      let vals = [0.2, 0.4, 0.6, 0.8]
      Leaf(Value(vals[rng.next_int(vals.length())]))
    }
  } else {
    match rng.next_int(5) {
      0 => {
        let n = 2 + rng.next_int(3)
        let items = Array::makei(n, _ => rand_ctrl_tree(rng, depth - 1))
        Combine(Sequence(ReadOnlyArray::from_array(items)))
      }
      1 => {
        let items = [
          rand_ctrl_tree(rng, depth - 1),
          rand_ctrl_tree(rng, depth - 1),
        ]
        Combine(Stack(ReadOnlyArray::from_array(items)))
      }
      2 => Combine(Reverse(rand_ctrl_tree(rng, depth - 1)))
      3 => Combine(Fast(rand_ctrl_tree(rng, depth - 1), ts(2L, 1L)))
      _ => Combine(Silence)
    }
  }
}

///|
fn rand_voice_tree(
  rng : ParityRng,
  depth : Int32,
) -> PatternTree[@sound.Sound] raise {
  if depth <= 0 || rng.next_int(2) == 0 {
    Leaf(rand_sound(rng))
  } else {
    match rng.next_int(4) {
      0 => {
        let items = [
          rand_voice_tree(rng, depth - 1),
          rand_voice_tree(rng, depth - 1),
        ]
        Combine(Sequence(ReadOnlyArray::from_array(items)))
      }
      1 => {
        let items = [
          rand_voice_tree(rng, depth - 1),
          rand_voice_tree(rng, depth - 1),
        ]
        Combine(Stack(ReadOnlyArray::from_array(items)))
      }
      2 => Combine(Reverse(rand_voice_tree(rng, depth - 1)))
      _ => Combine(Silence)
    }
  }
}

///|
fn rand_slice_tree(
  rng : ParityRng,
  count : Int32,
  depth : Int32,
) -> PatternTree[Int32] {
  if depth <= 0 || rng.next_int(3) == 0 {
    Leaf(rng.next_int(count))
  } else {
    match rng.next_int(4) {
      0 => {
        let n = 2 + rng.next_int(3)
        let items = Array::makei(n, _ => rand_slice_tree(rng, count, depth - 1))
        Combine(Sequence(ReadOnlyArray::from_array(items)))
      }
      1 => {
        let items = [
          rand_slice_tree(rng, count, depth - 1),
          rand_slice_tree(rng, count, depth - 1),
        ]
        Combine(Stack(ReadOnlyArray::from_array(items)))
      }
      2 => Combine(Reverse(rand_slice_tree(rng, count, depth - 1)))
      _ => Combine(Silence)
    }
  }
}

///|
fn rand_expr(rng : ParityRng, depth : Int32) -> PatternExpr raise {
  if depth <= 0 {
    match rng.next_int(4) {
      0 => PatternExpr(Combine(Silence))
      1 => {
        let pitches = [48.0, 55.0, 60.0, 64.0, 67.0]
        PatternExpr(
          Play(
            @sound.Note(
              rand_sound(rng),
              pitch=pitches[rng.next_int(pitches.length())],
            ),
          ),
        )
      }
      2 =>
        PatternExpr(
          Chord(rand_sound(rng), ReadOnlyArray::from_array([60, 64, 67])),
        )
      _ => play_expr("bd", pitch=60.0)
    }
  } else {
    match rng.next_int(17) {
      0 => {
        let n = 1 + rng.next_int(3)
        let items = Array::makei(n, _ => rand_expr(rng, depth - 1))
        seq_expr(items)
      }
      1 => {
        let n = 1 + rng.next_int(2)
        let items = Array::makei(n, _ => rand_expr(rng, depth - 1))
        stack_expr(items)
      }
      2 => PatternExpr(Combine(Reverse(rand_expr(rng, depth - 1))))
      3 => {
        let f = match rng.next_int(3) {
          0 => ts(2L, 1L)
          1 => ts(3L, 2L)
          _ => ts(1L, 1L)
        }
        PatternExpr(Combine(Fast(rand_expr(rng, depth - 1), f)))
      }
      4 => {
        let f = match rng.next_int(2) {
          0 => ts(2L, 1L)
          _ => ts(3L, 2L)
        }
        PatternExpr(Combine(Slow(rand_expr(rng, depth - 1), f)))
      }
      5 => {
        let c = @time.CycleCount::CycleCount(1 + rng.next_int(4))
        PatternExpr(Combine(Iter(rand_expr(rng, depth - 1), c)))
      }
      6 => {
        let start = rng.next_int(2)
        let count = @time.CycleCount::CycleCount(1 + rng.next_int(2))
        PatternExpr(
          Combine(
            LoopCycle(
              rand_expr(rng, depth - 1),
              @time.CycleLoop(start, cycles=count),
            ),
          ),
        )
      }
      7 => {
        let sc = @pattern.Scramble(
          2 + rng.next_int(3),
          probability=@pattern.Probability(0.5),
          seed=1 + rng.next_int(10),
        )
        PatternExpr(Combine(Scramble(rand_expr(rng, depth - 1), sc)))
      }
      8 => {
        let n = @pattern.PlyCount::PlyCount(1 + rng.next_int(3))
        PatternExpr(Combine(Ply(rand_expr(rng, depth - 1), n)))
      }
      9 => {
        let r = @rhythm.Rhythm::euclid(pulses=3, steps=8)
        PatternExpr(Combine(Euclid(rand_expr(rng, depth - 1), r)))
      }
      10 =>
        PatternExpr(
          Combine(
            Degrade(
              rand_expr(rng, depth - 1),
              @pattern.Probability(0.5),
              Some(rng.next_int(3)),
            ),
          ),
        )
      11 => {
        let c = @time.CycleCount::CycleCount(1 + rng.next_int(3))
        PatternExpr(
          Combine(
            Every(rand_expr(rng, depth - 1), rand_expr(rng, depth - 1), c),
          ),
        )
      }
      12 =>
        PatternExpr(Jux(rand_expr(rng, depth - 1), rand_expr(rng, depth - 1)))
      13 =>
        PatternExpr(
          Instruments(rand_expr(rng, depth - 1), rand_voice_tree(rng, 1)),
        )
      14 => {
        let count = 2 + rng.next_int(3)
        PatternExpr(
          Slice(
            rand_expr(rng, depth - 1),
            rand_slice_tree(rng, count, 1),
            count,
          ),
        )
      }
      15 => {
        let ctrl : ScoreControl = match rng.next_int(3) {
          0 => Common(Gain)
          1 => Common(Pan)
          _ => Common(LowpassCutoff)
        }
        PatternExpr(SetControl(rand_expr(rng, depth - 1), ctrl, 0.5))
      }
      _ => {
        let ctrl : ScoreControl = match rng.next_int(3) {
          0 => Common(Gain)
          1 => Common(Pan)
          _ => Common(LowpassCutoff)
        }
        PatternExpr(
          ModulateControl(
            rand_expr(rng, depth - 1),
            rand_ctrl_tree(rng, 1),
            ctrl,
          ),
        )
      }
    }
  }
}

///|
fn canonical_event_row(
  whole : @time.Span,
  part : @time.Span,
  value : ScoreEvent,
) -> String {
  let ctrls = value.controls
    .entries()
    .iter()
    .map(entry => {
      let rounded = (entry.1 * 1.0e9).round() / 1.0e9
      "\{entry.0.name()}=\{rounded}"
    })
    .collect()
  ctrls.sort()
  "\{part.start.numerator}/\{part.start.denominator}|\{part.end.numerator}/\{part.end.denominator}|\{whole.start.numerator}/\{whole.start.denominator}|\{whole.end.numerator}/\{whole.end.denominator}|\{value.note.sound.name()}@\{value.note.pitch}|\{ctrls.join(",")}"
}

///|
fn assert_vm_parity_multiset(
  expr : PatternExpr,
  span : @time.Span,
  label~ : String = "",
) -> Unit raise {
  let expected = expr
    .to_snapshot()
    .query(span)
    .map(item => {
      let ev = item.event()
      canonical_event_row(ev.whole.unwrap(), ev.part, ev.value)
    })
  let prog = ScoreProgram::compile_expr(expr)
  let actual = ScoreVM()
    .events(prog, during=span)
    .map(ev => canonical_event_row(ev.whole, ev.part, ev.value))
  expected.sort()
  actual.sort()
  if actual != expected {
    fail(
      "\{label}: multiset mismatch (actual=\{actual.length()}, expected=\{expected.length()})",
    )
  }
}

///|
test "ScoreVM parity: randomized 1000 PatternExpr across full and partial spans" {
  let rng : ParityRng = { state: 0x9E3779B97F4A7C15UL, }
  let spans = [
    span_cycles(0, 2),
    @time.Span(@time.Rational(5L, 8L), @time.Rational(3L, 4L)),
    @time.Span(@time.Rational(1L, 3L), @time.Rational(5L, 3L)),
  ]
  for i in 0..<1000 {
    let expr = rand_expr(rng, 3)
    for si in 0..<spans.length() {
      assert_vm_parity_multiset(expr, spans[si], label="rand_\{i}_s\{si}")
    }
  }
}

///|
test "ScoreVM: DAG memoization, extended budgets, and worst-case static cost" {
  // 1. DAG sharing: 10 nested `every(2, rev())` sharing subexpressions must
  //    compile in linear op count (not 2^10 exponential blowup).
  let mut shared = play_expr("bd")
  for _ in 0..<10 {
    let revd = PatternExpr(Combine(Reverse(shared)))
    shared = PatternExpr(
      Combine(Every(shared, revd, @time.CycleCount::CycleCount(2))),
    )
  }
  let dag_prog = ScoreProgram::compile_expr(shared)
  assert_true(dag_prog.instruction_count < 64)

  // 2. Extended budgets: scramble(128), 9x degradeBy, 5x Instruments, 9x ModulateControl
  let sc128 = PatternExpr(
    Combine(
      Scramble(
        play_expr("bd"),
        @pattern.Scramble(128, probability=@pattern.Probability(0.5), seed=1),
      ),
    ),
  )
  let sc_prog = ScoreProgram::compile_expr(sc128)
  assert_eq(sc_prog.static_cost_per_cycle, 128)

  let mut deg9 = play_expr("bd")
  for i in 0..<9 {
    deg9 = PatternExpr(
      Combine(Degrade(deg9, @pattern.Probability(0.25), Some(i))),
    )
  }
  ignore(ScoreProgram::compile_expr(deg9))

  let mut inst5 = play_expr("bd")
  for _ in 0..<5 {
    inst5 = PatternExpr(Instruments(inst5, Leaf(sound_by_name("cp"))))
  }
  ignore(ScoreProgram::compile_expr(inst5))

  let mut mod9 = play_expr("bd")
  let pair : PatternTree[ControlInput] = Combine(
    Sequence(ReadOnlyArray::from_array([Leaf(Value(0.9)), Leaf(Value(0.8))])),
  )
  for _ in 0..<9 {
    mod9 = PatternExpr(ModulateControl(mod9, pair, Common(Gain)))
  }
  ignore(ScoreProgram::compile_expr(mod9))

  // 3. static_cost_per_cycle accounts for Scramble slots and Song section rate
  let sc4 = PatternExpr(
    Combine(
      Scramble(
        play_expr("bd"),
        @pattern.Scramble(4, probability=@pattern.Probability(0.5), seed=1),
      ),
    ),
  )
  assert_eq(ScoreProgram::compile_expr(sc4).static_cost_per_cycle, 4)

  let song_rate4 = ScoreProgram::compile_song(
    [
      SongSection::from_expr(
        start=@time.Rational::zero(),
        end=@time.Rational::from_int(1),
        rate=ts(4L, 1L),
        root=seq_expr([
          play_expr("bd"),
          play_expr("sd"),
          play_expr("hh"),
          play_expr("cp"),
        ]),
      ),
    ],
    duration=@time.Rational::from_int(1),
  )
  assert_eq(song_rate4.static_cost_per_cycle, 16)
}

///|
test "ScoreVM: compiler normalization and Sequence/Weighted slot-narrowing parity" {
  let bd = play_expr("bd")
  let sd = play_expr("sd")
  let hh = play_expr("hh")
  let silent = PatternExpr(Combine(Silence))
  let two = @pattern.TimeScale(@time.Rational::from_int(2))
  let three_halves = @pattern.TimeScale(@time.Rational(3L, 2L))

  // 1. Adjacent Scale fusion cancels inverse scales back to the leaf instruction.
  let cancelled = PatternExpr(
    Combine(Slow(PatternExpr(Combine(Fast(bd, two))), two)),
  )
  let cancelled_prog = ScoreProgram::compile_expr(cancelled)
  assert_true(
    cancelled_prog.mode is Loop(root) &&
    cancelled_prog.instructions[root.0] is Play(..),
  )
  assert_vm_parity_multiset(cancelled, span_cycles(0, 2), label="scale_cancel")

  // 2. Nested Stack flattening + Silence absorption collapses to one flat Stack.
  let nested_stack = PatternExpr(
    Combine(
      Stack([
        PatternExpr(Combine(Stack([bd, silent]))),
        PatternExpr(Combine(Fast(silent, two))),
        PatternExpr(Combine(Stack([sd, hh]))),
      ]),
    ),
  )
  let stack_prog = ScoreProgram::compile_expr(nested_stack)
  assert_true(
    stack_prog.mode is Loop(root) &&
    stack_prog.instructions[root.0] is Stack(count=3, ..),
  )
  assert_vm_parity_multiset(nested_stack, span_cycles(0, 2), label="flat_stack")

  // 3. Weighted with uniform weights lowers to Sequence, and unequal weights
  //    match snapshot across narrow audio-block and exact slot-boundary spans.
  let uniform_weighted = PatternExpr(
    Combine(Weighted(@pattern.WeightedSlots([(bd, 3), (silent, 3), (sd, 3)]))),
  )
  let uniform_prog = ScoreProgram::compile_expr(uniform_weighted)
  assert_true(
    uniform_prog.mode is Loop(root) &&
    uniform_prog.instructions[root.0] is Sequence(count=3, ..),
  )
  let unequal_weighted = PatternExpr(
    Combine(
      Weighted(
        @pattern.WeightedSlots([
          (bd, 2),
          (silent, 1),
          (sd, 3),
          (hh, 1),
          (PatternExpr(Combine(Fast(bd, three_halves))), 2),
        ]),
      ),
    ),
  )
  let rev_weighted = PatternExpr(Combine(Reverse(unequal_weighted)))
  let modulated_weighted = PatternExpr(
    ModulateControl(
      unequal_weighted,
      Combine(
        Weighted(
          @pattern.WeightedSlots([
            (Leaf(Value(0.25)), 2),
            (Leaf(Value(0.75)), 3),
            (Leaf(Value(1.0)), 1),
          ]),
        ),
      ),
      Common(Gain),
    ),
  )
  let spans = [
    span_cycles(0, 2),
    @time.Span(@time.Rational(17L, 90L), @time.Rational(18L, 90L)),
    @time.Span(@time.Rational(2L, 9L), @time.Rational(3L, 9L)),
    @time.Span(@time.Rational(1L, 3L), @time.Rational(2L, 3L)),
  ]
  for span in spans {
    assert_vm_parity_multiset(uniform_weighted, span, label="uniform_weighted")
    assert_vm_parity_multiset(unequal_weighted, span, label="unequal_weighted")
    assert_vm_parity_multiset(rev_weighted, span, label="rev_weighted")
    assert_vm_parity_multiset(
      modulated_weighted,
      span,
      label="modulated_weighted",
    )
  }
}

///|
test "ScoreVM: Scramble/Euclid narrow-window and lazy Degrade seed parity" {
  let base = seq_expr([
    play_expr("bd", pitch=60.0),
    play_expr("sd", pitch=62.0),
    play_expr("hh", pitch=64.0),
    play_expr("cp", pitch=67.0),
  ])
  let scramble = PatternExpr(
    Combine(
      Scramble(
        base,
        @pattern.Scramble(16, probability=@pattern.Probability(0.7), seed=42),
      ),
    ),
  )
  let euclid = PatternExpr(
    Combine(
      Euclid(base, @rhythm.Rhythm::euclid(pulses=7, steps=16, rotation=3)),
    ),
  )
  let degraded_stack = PatternExpr(
    Combine(
      Degrade(stack_expr([scramble, euclid]), @pattern.Probability(0.45), None),
    ),
  )
  let spans = [
    span_cycles(0, 2),
    @time.Span(@time.Rational(17L, 90L), @time.Rational(18L, 90L)),
    @time.Span(@time.Rational(3L, 16L), @time.Rational(4L, 16L)),
    @time.Span(@time.Rational(5L, 16L), @time.Rational(9L, 16L)),
  ]
  for span in spans {
    assert_vm_parity_multiset(scramble, span, label="scramble_narrow")
    assert_vm_parity_multiset(euclid, span, label="euclid_narrow")
    assert_vm_parity_multiset(degraded_stack, span, label="degraded_stack")
  }
}
