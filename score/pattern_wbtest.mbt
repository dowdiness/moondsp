///|
test "PatternExpr hash_seed collision does not alias distinct values" {
  let saved = next_pattern_expr_hash_seed.val
  next_pattern_expr_hash_seed.val = 42
  let first = rest()
  next_pattern_expr_hash_seed.val = 42
  let second = sample("ping")
  next_pattern_expr_hash_seed.val = 42
  let third = rest()
  next_pattern_expr_hash_seed.val = saved
  assert_eq(first.expr().hash_seed, second.expr().hash_seed)
  assert_eq(first.expr().hash_seed, third.expr().hash_seed)
  assert_true(first.expr() != second.expr())
  assert_true(first.expr() != third.expr())
  let expr_memo : Map[PatternExpr, Int32] = Map([])
  expr_memo.set(first.expr(), 1)
  expr_memo.set(second.expr(), 2)
  expr_memo.set(third.expr(), 3)
  assert_eq(expr_memo.get(first.expr()), Some(1))
  assert_eq(expr_memo.get(second.expr()), Some(2))
  assert_eq(expr_memo.get(third.expr()), Some(3))
  let combined = sequence([first, second])
  let samples : Array[String] = []
  combined.expr().each_heard_sample(s => samples.push(s.name()))
  assert_eq(samples, ["ping"])
  let seen : Set[PatternExpr] = Set([])
  assert_true(seen.insert_and_check(first.expr()))
  assert_true(seen.insert_and_check(second.expr()))
  assert_false(seen.insert_and_check(first.expr()))
}

///|
priv suberror StopVisit {
  StopVisit(String)
}

///|
test "PatternExpr::each_heard_sample propagates errors raised by visit" {
  let phrase = sequence([sample("ping"), sample("ping")])
  let mut caught = ""
  phrase.expr().each_heard_sample(s => raise StopVisit(s.name())) catch {
    StopVisit(name) => caught = name
  }
  assert_eq(caught, "ping")
}

///|
test "SourceAnchors propagates atom, frame, signal, and binding without altering ContentSeed" {
  let epoch = @identity.SourceEpoch::SourceEpoch(1L)
  let atom = @identity.SourceAtomId::SourceAtomId(epoch, 10L)
  let signal_atom = @identity.SourceAtomId::SourceAtomId(epoch, 20L)
  let frame = @identity.SourceFrameId::SourceFrameId(epoch, 30L)
  let def_id = @identity.DefinitionId::DefinitionId(epoch, 40L)
  let ref_id = @identity.ReferenceId::ReferenceId(epoch, 50L)
  let bind_id = @identity.ReferenceBindingId::ReferenceBindingId(epoch, 60L)

  let chord = PatternExpr(Chord(ReadOnlyArray::from_array([60, 64, 67])))
  let ref_site = @identity.PatternNodeId::from_string("ref:lead:0")
  let ref_expr = PatternExpr(Reference(ref_site, chord, label=Some("lead")))
  let modulated = PatternExpr(
    ModulateControl(
      ref_expr,
      Leaf(Signal(Sine, low=-1.0, high=1.0, rate=@pattern.TimeScale::unit())),
      Pan,
    ),
  )

  let anchors = SourceAnchors()
  anchors.attach_atom(chord, atom)
  anchors.attach_frame(chord, frame)
  anchors.attach_node_id(
    chord,
    @identity.PatternNodeId::from_string("chord:C:0"),
  )
  anchors.attach_binding(
    ref_expr,
    ReferenceBinding(definition_id=def_id, reference=ref_id, binding=bind_id),
  )
  anchors.attach_signal(modulated, signal_atom)

  let (plain_doc, plain_seed) = modulated.to_doc_with_seed()
  let (tracked_doc, tracked_seed) = modulated.to_doc_with_seed(anchors~)
  assert_eq(plain_seed, tracked_seed)
  ignore(plain_doc.lower())

  let snapshot = tracked_doc.lower_tracked()
  let events = snapshot.query(first_cycle)
  assert_eq(events.length(), 3)
  for ev in events {
    assert_eq(ev.origin().atom(), atom)
    assert_eq(ev.source_frame(), Some(frame))
    assert_eq(ev.controls().signal_source(Pan), Some(signal_atom))
    let bindings = ev.origin().bindings()
    assert_eq(bindings.length(), 1)
    assert_eq(bindings[0].definition(), def_id)
    assert_eq(bindings[0].reference(), ref_id)
    assert_eq(bindings[0].id(), bind_id)
  }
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
test "ScoreDocCompiler shares DAG evaluation and disambiguates duplicate SetControl nodes" {
  let base = PatternExpr(Hit(Kick))
  let left = PatternExpr(SetControl(base, @pattern.ControlSetting(Gain, 0.5)))
  let right = PatternExpr(SetControl(base, @pattern.ControlSetting(Gain, 0.5)))
  let stacked = PatternExpr(
    Combine(Stack(ReadOnlyArray::from_array([left, right]))),
  )

  let anchors = SourceAnchors()
  let compiler = ScoreDocCompiler(anchors~)
  let doc_a = compiler.compile(stacked)
  let doc_b = compiler.compile(base)
  assert_true(doc_a.contains_node(doc_b.root()))
  assert_eq(doc_a.lower().query(first_cycle).length(), 2)
}

///|
test "SourceAnchors applies deterministic structural IDs, control step IDs, and Degrade p>=1 frames" {
  let epoch = @identity.SourceEpoch::SourceEpoch(3L)
  let frame = @identity.SourceFrameId::SourceFrameId(epoch, 100L)
  let hit = PatternExpr(Hit(Kick))
  let degraded = PatternExpr(
    Combine(Degrade(hit, @pattern.Probability::Probability(1.0), None)),
  )
  let steps : PatternTree[ControlInput] = Combine(
    Sequence(ReadOnlyArray::from_array([Leaf(Value(0.5)), Leaf(Value(0.5))])),
  )
  let modulated = PatternExpr(ModulateControl(hit, steps, Gain))

  let anchors = SourceAnchors()
  anchors.attach_frame(degraded, frame)
  let step_a = @identity.PatternNodeId::from_string("s:control:gain.3a.0.5:0")
  let step_b = @identity.PatternNodeId::from_string("s:control:gain.3a.0.50:0")
  anchors.attach_control_ids(
    modulated,
    ReadOnlyArray::from_array([step_a, step_b]),
  )

  let compiler = ScoreDocCompiler(anchors~)
  let deg_doc = compiler.compile(degraded)
  assert_eq(deg_doc.lower().query(first_cycle).length(), 0)

  let (plain_doc, plain_seed) = modulated.to_doc_with_seed()
  let (anchored_doc, anchored_seed) = compiler.compile_with_seed(modulated)
  assert_eq(plain_seed, anchored_seed)
  ignore(plain_doc.lower())
  assert_true(anchored_doc.root().value().contains(step_a.value()))
  assert_true(anchored_doc.root().value().contains(step_b.value()))
}
