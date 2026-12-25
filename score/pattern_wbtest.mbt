///|
test "PatternExpr hash_seed collision does not alias distinct values" {
  let note_a = PatternExpr(Play(@sound.Note(@sound.default_sound, pitch=60.0)))
  let note_b = PatternExpr(Play(@sound.Note(@sound.default_sound, pitch=61.0)))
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
  let dup_a = PatternExpr(Play(@sound.Note(@sound.default_sound, pitch=60.0)))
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

  let tree_a : PatternTree[Int32] = Leaf(1)
  let tree_b : PatternTree[Int32] = Leaf(2)
  let slice_a = PatternExpr(Slice(note_a, tree_a, 4))
  let slice_b = PatternExpr(Slice(note_a, tree_b, 4))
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
  anchors.attach_frame(chord, frame)
  anchors.attach_binding(
    ref_expr,
    ReferenceBinding(definition_id=def_id, reference=ref_id, binding=bind_id),
  )
  anchors.attach_signal(modulated, signal_atom)

  let prog = ScoreProgram::compile_expr(modulated, anchors~)
  let events = ScoreVM().events(prog, during=vm_span_cycles(0, 1))
  assert_eq(events.length(), 3)
  for ev in events {
    assert_eq(ev.atom, Some(atom))
    assert_eq(ev.references.length(), 1)
    assert_eq(ev.references[0].node_id, ref_site)
    assert_eq(ev.references[0].label, Some("lead"))
    match ev.references[0].binding {
      Some(b) => {
        assert_eq(b.definition(), def_id)
        assert_eq(b.reference(), ref_id)
        assert_eq(b.binding(), bind_id)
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
test "Degrade p>=1 silences all events and duplicate SetControl nodes preserve both layers" {
  let hit = sound("ping").expr()
  let degraded = PatternExpr(
    Combine(Degrade(hit, @pattern.Probability::Probability(1.0), None)),
  )
  assert_eq(
    ScoreVM()
    .events(ScoreProgram::compile_expr(degraded), during=vm_span_cycles(0, 1))
    .length(),
    0,
  )

  let left = PatternExpr(SetControl(hit, Common(Gain), 0.5))
  let right = PatternExpr(SetControl(hit, Common(Gain), 0.5))
  let stacked = PatternExpr(
    Combine(Stack(ReadOnlyArray::from_array([left, right]))),
  )
  assert_eq(
    ScoreVM()
    .events(ScoreProgram::compile_expr(stacked), during=vm_span_cycles(0, 1))
    .length(),
    2,
  )
}
