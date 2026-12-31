///|
test "PatternExpr hash_seed collision does not alias distinct values" {
  let note_a = PatternExpr(
    Play(@palette.Note(@palette.default_sound, pitch=60.0)),
  )
  let note_b = PatternExpr(
    Play(@palette.Note(@palette.default_sound, pitch=61.0)),
  )
  let map : Map[PatternExpr, Int32] = Map([])
  map[note_a] = 1
  map[note_b] = 2
  assert_eq(map.length(), 2)
  assert_eq(map.get(note_a), Some(1))
  assert_eq(map.get(note_b), Some(2))
  assert_true(note_a != note_b)

  assert_true(note_a == note_a)
  assert_eq(Hash::hash(note_a), Hash::hash(note_a))
  // PatternExpr equality is pointer identity (physical_equal) for DAG memoization.
  let dup_a = PatternExpr(
    Play(@palette.Note(@palette.default_sound, pitch=60.0)),
  )
  assert_true(note_a != dup_a)
  map[dup_a] = 3
  assert_eq(map.length(), 3)
  assert_eq(map.get(note_a), Some(1))
  assert_eq(map.get(dup_a), Some(3))

  let seq_a = PatternExpr(
    Combine(Sequence(ReadOnlyArray::from_array([note_a, note_b]))),
  )
  let seq_b = PatternExpr(
    Combine(Sequence(ReadOnlyArray::from_array([note_b, note_a]))),
  )
  assert_true(seq_a != seq_b)

  let tree_a : PatternTree[RetriggerLeaf] = Leaf(Slice(1))
  let tree_b : PatternTree[RetriggerLeaf] = Leaf(Slice(2))
  let slice_a = PatternExpr(Retrigger(note_a, tree_a, slice_count=Some(4)))
  let slice_b = PatternExpr(Retrigger(note_a, tree_b, slice_count=Some(4)))
  assert_true(slice_a != slice_b)
}

///|
priv suberror StopVisit {
  StopVisit
}

///|
test "PatternExpr::each_heard_sample propagates errors raised by visit" {
  let hit = sound("ping").expr()
  let result : Result[Unit, StopVisit] = Ok(
    hit.each_heard_sample(fn(_) raise StopVisit { raise StopVisit }),
  ) catch {
    err => Err(err)
  }
  assert_true(result is Err(StopVisit))
}

///|
test "SourceAnchors propagates atom, signal, and binding without altering ContentSeed" {
  let epoch = @identity.SourceEpoch::SourceEpoch(1L)
  let atom = @identity.SourceAtomId::SourceAtomId(epoch, 10L)
  let signal_atom = @identity.SourceAtomId::SourceAtomId(epoch, 20L)
  let frame = @identity.SourceFrameId::SourceFrameId(epoch, 30L)
  let def_id = @identity.DefinitionId::DefinitionId(epoch, 40L)
  let ref_id = @identity.ReferenceId::ReferenceId(epoch, 50L)
  let bind_id = @identity.ReferenceBindingId::ReferenceBindingId(epoch, 60L)

  let chord = PatternExpr(
    Chord(@palette.default_sound, ReadOnlyArray::from_array([60, 64, 67])),
  )
  let ref_site = @identity.PatternNodeId::from_string("ref:lead:0")
  let ref_expr = PatternExpr(Reference(ref_site, chord, label=Some("lead")))
  let modulated = PatternExpr(
    Control(
      ref_expr,
      Common(Pan),
      Leaf(Signal(Sine, low=-1.0, high=1.0, rate=@pattern.TimeScale::unit())),
    ),
  )

  let anchors = SourceAnchors()
  anchors.attach_atom(chord, atom)
  anchors.attach_frame(chord, frame)
  anchors.attach_binding(
    ref_expr,
    ReferenceBinding(definition_id=def_id, reference=ref_id, binding=bind_id),
  )
  anchors.attach_signal(modulated, signal_atom)

  let prog = ScoreProgram::compile_expr(modulated, anchors~)
  let events = ScoreVM().events(prog, during=span_cycles(0, 1))
  assert_eq(events.length(), 3)
  for ev in events {
    assert_eq(ev.atom, Some(atom))
    assert_eq(ev.references.length(), 1)
    assert_eq(ev.references[0].node_id, ref_site)
    assert_eq(ev.references[0].label, Some("lead"))
    match ev.references[0].binding {
      Some(b) => {
        assert_eq(b.definition, def_id)
        assert_eq(b.reference, ref_id)
        assert_eq(b.binding, bind_id)
      }
      None => fail("expected reference binding")
    }
  }
  assert_eq(modulated.control_traces(signal_atom, anchors~).length(), 1)
  assert_eq(anchors.frame_for(chord), Some(frame))
}

///|
test "ReferenceBinding rejects IDs from different source epochs" {
  let e1 = @identity.SourceEpoch::SourceEpoch(1L)
  let e2 = @identity.SourceEpoch::SourceEpoch(2L)
  let result = Ok(
    ReferenceBinding(
      definition_id=@identity.DefinitionId::DefinitionId(e1, 1L),
      reference=@identity.ReferenceId::ReferenceId(e2, 2L),
      binding=@identity.ReferenceBindingId::ReferenceBindingId(e1, 3L),
    ),
  ) catch {
    err => Err(err)
  }
  assert_true(result is Err(@identity.InvalidId(_)))
}

///|
test "Degrade p>=1 silences all events and duplicate Control nodes preserve both layers" {
  let hit = sound("ping").expr()
  let degraded = PatternExpr(
    Combine(Degrade(hit, @pattern.Probability::Probability(1.0), None)),
  )
  assert_eq(
    ScoreVM()
    .events(ScoreProgram::compile_expr(degraded), during=span_cycles(0, 1))
    .length(),
    0,
  )

  let left = PatternExpr(Control(hit, Common(Gain), Leaf(Value(0.5))))
  let right = PatternExpr(Control(hit, Common(Gain), Leaf(Value(0.5))))
  let stacked = PatternExpr(
    Combine(Stack(ReadOnlyArray::from_array([left, right]))),
  )
  assert_eq(
    ScoreVM()
    .events(ScoreProgram::compile_expr(stacked), during=span_cycles(0, 1))
    .length(),
    2,
  )
}

///|
test "ControlValue accepts Double, Int32, and ControlPattern with eager constant folding" {
  let base = note(60.0)
  // Double and Int32 literals both compile and produce identical seeds for equal values
  let gain_double = base.gain(1.0)
  let gain_int = base.gain(1)
  assert_eq(gain_double.expr().seed(), gain_int.expr().seed())
  assert_eq(base.pan(0).expr().seed(), base.pan(0.0).expr().seed())

  // Constant folding: single-step, all-equal steps, degenerate signal, and transformed constants
  let fixed_half = base.gain(0.5)
  let one_step = base.gain(steps([0.5]))
  let equal_steps = base.gain(steps([0.5, 0.5, 0.5]))
  let flat_sine = base.gain(sine(low=0.5, high=0.5))
  let transformed_const = base.gain(steps([0.5]).fast(2).slow(3).reverse())
  assert_eq(one_step.expr().seed(), fixed_half.expr().seed())
  assert_eq(equal_steps.expr().seed(), fixed_half.expr().seed())
  assert_eq(flat_sine.expr().seed(), fixed_half.expr().seed())
  assert_eq(transformed_const.expr().seed(), fixed_half.expr().seed())

  // Varying ControlPattern: step sequence and continuous signals
  let stepped = base.fast(2).gain(steps([0.25, 0.75]))
  let events = stepped.events(during=span_cycles(0, 1))
  assert_eq(events.length(), 2)
  assert_eq(events[0].value.controls.get(Gain), Some(0.25))
  assert_eq(events[1].value.controls.get(Gain), Some(0.75))

  // Generic Pattern::control works for any common control and LFO signal,
  // and .slow/.fast folds directly into Signal.rate for the fast FollowSignal bus.
  let lfo = sine(low=200.0, high=2000.0).slow(2)
  let filtered = base.control(LowpassCutoff, lfo)
  let program = filtered.compile()
  assert_eq(program.buses.length(), 1)
  assert_eq(program.buses[0].rate.factor, @time.Rational(1L, 2L))

  // Control on rest() compiles directly to silence with 0 buses
  let silent_ctrl = rest().gain(cosine(low=0.1, high=0.9).fast(2))
  assert_eq(silent_ctrl.compile().buses.length(), 0)
  assert_eq(silent_ctrl.events(during=span_cycles(0, 1)).length(), 0)
}

///|
test "ControlValue validates fixed values, step sequences, and both signal endpoints" {
  let base = note(60.0)
  let bad_scalar = Ok(base.room(-0.5)) catch { e => Err(e) }
  assert_true(bad_scalar is Err(@pattern.InvalidControl(ReverbSend, _)))

  let bad_nan = Ok(base.gain(0.0 / 0.0)) catch { e => Err(e) }
  assert_true(bad_nan is Err(@pattern.InvalidControl(Gain, _)))

  let bad_step = Ok(base.room(steps([0.5, -0.1]))) catch { e => Err(e) }
  assert_true(bad_step is Err(@pattern.InvalidControl(ReverbSend, _)))

  let bad_signal_low = Ok(base.room(sine(low=-0.2, high=0.5))) catch {
    e => Err(e)
  }
  assert_true(bad_signal_low is Err(@pattern.InvalidControl(ReverbSend, _)))

  // Inverted range (low > high) is allowed when both endpoints are valid
  let inverted = base.pan(ramp(low=1.0, high=-1.0))
  assert_eq(inverted.compile().buses.length(), 1)

  let bad_signal_high = Ok(base.room(triangle(low=0.5, high=2.0))) catch {
    e => Err(e)
  }
  assert_true(bad_signal_high is Err(@pattern.InvalidControl(ReverbSend, _)))
}

///|
test "ControlPattern supports default signal ranges, ArrayView slices, and namespaced constructors" {
  let base = note(60.0)

  // Default [0.0, 1.0] range and partial override
  let unit_sine = base.gain(sine())
  let explicit_unit_sine = base.gain(ControlPattern::sine(low=0.0, high=1.0))
  assert_eq(unit_sine.expr().seed(), explicit_unit_sine.expr().seed())

  let partial_sine = base.gain(sine(low=0.2))
  let explicit_partial = base.gain(signal(Sine, low=0.2, high=1.0))
  assert_eq(partial_sine.expr().seed(), explicit_partial.expr().seed())

  // ArrayView slice and FixedArray accepted without copying
  let arr : Array[Double] = [0.1, 0.25, 0.75, 0.9]
  let from_slice = base.fast(2).gain(ControlPattern::steps(arr[1:3]))
  let from_array = base.fast(2).gain(steps([0.25, 0.75]))
  assert_eq(from_slice.expr().seed(), from_array.expr().seed())

  let fixed : FixedArray[Double] = [0.5, 0.5]
  let from_fixed = base.gain(steps(fixed))
  assert_eq(from_fixed.expr().seed(), base.gain(0.5).expr().seed())
}

///|
test "Retrigger without slice does not charge Begin/End control depth in ScoreVM" {
  let mut struct_expr = note(60.0).expr()
  let mut slice_expr = note(60.0).expr()
  let pulse_tree : PatternTree[RetriggerLeaf] = Leaf(Pulse)
  let slice_tree : PatternTree[RetriggerLeaf] = Leaf(Slice(0))
  for _ in 0..<33 {
    struct_expr = PatternExpr(
      Retrigger(struct_expr, pulse_tree, slice_count=None),
    )
    slice_expr = PatternExpr(
      Retrigger(slice_expr, slice_tree, slice_count=Some(4)),
    )
  }
  let struct_prog = ScoreProgram::compile(struct_expr)
  assert_true(struct_prog.instructions.length() > 0)
  let slice_result : Result[ScoreProgram, VmCompileError] = Ok(
    ScoreProgram::compile(slice_expr),
  ) catch {
    err => Err(err)
  }
  assert_true(slice_result is Err(ControlDepthExceeded(66)))
}
