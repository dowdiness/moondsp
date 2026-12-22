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
