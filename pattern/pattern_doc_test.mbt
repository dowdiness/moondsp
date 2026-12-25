///|
fn pid(value : String) -> @identity.PatternNodeId {
  @identity.PatternNodeId::from_string(value) catch {
    _ => abort("expected valid pattern node id")
  }
}

///|
fn scale(num : Int64, den : Int64) -> @pattern.TimeScale {
  try! TimeScale(@time.Rational(num, den))
}

///|
fn times(count : Int64) -> @pattern.TimeScale {
  scale(count, 1L)
}

///|
fn cycle_count(count : Int32) -> @time.CycleCount {
  try! @time.CycleCount(count)
}

///|
fn rhythm(
  pulses : Int32,
  steps : Int32,
  rotation~ : Int32 = 0,
) -> @rhythm.Rhythm {
  try! @rhythm.Rhythm::euclid(pulses~, steps~, rotation~)
}

///|
fn chance(value : Double) -> @pattern.Probability {
  try! Probability(value)
}

///|
fn[A] weighted(slots : Array[(A, Int32)]) -> @pattern.WeightedSlots[A] {
  try! WeightedSlots(slots)
}

///|
fn doc_span(
  b_num : Int32,
  b_den : Int32,
  e_num : Int32,
  e_den : Int32,
) -> @time.Span {
  @time.Span(
    @time.Rational(b_num.to_int64(), b_den.to_int64()),
    @time.Rational(e_num.to_int64(), e_den.to_int64()),
  )
}

///|
fn unwrap_doc(
  build : () -> @pattern.PatternDoc[@pattern.ControlMap] raise @pattern.PatternDocError,
) -> @pattern.PatternDoc[@pattern.ControlMap] {
  build() catch {
    _ => abort("expected pattern doc")
  }
}

///|
fn unwrap_snapshot(
  build : () -> @pattern.PatternSnapshot[@pattern.ControlMap, Unit] raise @pattern.PatternDocError,
) -> @pattern.PatternSnapshot[@pattern.ControlMap, Unit] {
  build() catch {
    _ => abort("expected pattern snapshot")
  }
}

///|
fn assert_pattern_event_path(
  event : @pattern.SnapshotEvent[@pattern.ControlMap, Unit],
  expected : Array[String],
) -> Unit {
  let nodes = event.pattern_nodes()
  if nodes.length() != expected.length() {
    abort("unexpected pattern source path length")
  }
  for index in 0..<expected.length() {
    if nodes[index] != pid(expected[index]) {
      abort("unexpected pattern source path")
    }
  }
}

///|
fn unwrap_revision(
  build : () -> @identity.Revision raise @pattern.PatternDocError,
) -> @identity.Revision {
  build() catch {
    _ => abort("expected pattern node revision")
  }
}

///|
fn edited_leaf_doc(
  edit_count : Int32,
  value : Int32,
) -> @pattern.PatternDoc[@pattern.ControlMap] {
  let count = edit_count.abs() % 8 + 1
  let mut doc = @pattern.PatternDoc::pure(id=pid("leaf"), value=n(value))
  for i in 0..<count {
    doc = unwrap_doc(() => {
      doc.replace_with_pure(id=pid("leaf"), value=n(value + i))
    })
  }
  doc
}

///|
fn revisioned_leaf_doc(
  id_value : String,
  revision : Int32,
  value : Int32,
) -> @pattern.PatternDoc[@pattern.ControlMap] {
  let mut doc = @pattern.PatternDoc::pure(id=pid(id_value), value=n(value))
  for i in 0..<revision {
    doc = unwrap_doc(() => {
      doc.replace_with_pure(id=pid(id_value), value=n(value + i + 1))
    })
  }
  doc
}

///|
test "PatternDoc::pure lowers to runtime Pat" {
  let doc = @pattern.PatternDoc::pure(id=pid("leaf"), value=n(7))
  let snapshot = unwrap_snapshot(() => doc.lower())
  inspect(snapshot.revision().value(), content="0")
  inspect(snapshot.root().value(), content="leaf")
  let events = snapshot.pat().query(doc_span(0, 1, 1, 1))
  inspect(events.length(), content="1")
  @debug.assert_eq(events[0].value, n(7))
}

///|
test "PatternDoc::fast adds stable root and bumps revision" {
  let doc = unwrap_doc(() => {
    @pattern.PatternDoc::pure(id=pid("leaf"), value=n(7)).fast(
      id=pid("fast"),
      factor=times(2),
    )
  })
  inspect(doc.root().value(), content="fast")
  inspect(doc.revision().value(), content="1")
  inspect(doc.node_count(), content="2")
  assert_true(doc.contains_node(pid("leaf")))
  let events = unwrap_snapshot(() => doc.lower())
    .pat()
    .query(doc_span(0, 1, 1, 1))
  inspect(events.length(), content="2")
}

///|
test "PatternSnapshot::query_sourced_events tags fast ancestor and leaf path" {
  let doc = unwrap_doc(() => {
    @pattern.PatternDoc::pure(id=pid("leaf"), value=n(7)).fast(
      id=pid("fast"),
      factor=times(2),
    )
  })
  let snapshot = unwrap_snapshot(() => doc.lower())
  let events = snapshot.query(doc_span(0, 1, 1, 1))
  let raw_events = snapshot.pat().query(doc_span(0, 1, 1, 1))
  @debug.assert_eq(events.length(), raw_events.length())
  @debug.assert_eq(events.length(), 2)
  assert_pattern_event_path(events[0], ["fast", "leaf"])
  assert_pattern_event_path(events[1], ["fast", "leaf"])
  assert_true(events[0].pattern_node_path().leaf() == pid("leaf"))
  assert_true(events[0].event().value == raw_events[0].value)
  assert_true(events[1].event().part.start == raw_events[1].part.start)
}

///|
test "PatternSnapshot::query_sourced_events tags sequence and stack children" {
  let left = @pattern.PatternDoc::pure(id=pid("left"), value=n(1))
  let right = @pattern.PatternDoc::pure(id=pid("right"), value=n(2))
  let seq = unwrap_doc(() => {
    @pattern.PatternDoc::sequence(id=pid("seq"), docs=[left, right])
  })
  let seq_events = unwrap_snapshot(() => seq.lower()).query(
    doc_span(0, 1, 1, 1),
  )
  @debug.assert_eq(seq_events.length(), 2)
  assert_pattern_event_path(seq_events[0], ["seq", "left"])
  assert_pattern_event_path(seq_events[1], ["seq", "right"])
  assert_true(seq_events[0].event().value == n(1))
  assert_true(seq_events[1].event().value == n(2))
  let stack = unwrap_doc(() => {
    @pattern.PatternDoc::stack(id=pid("stack"), docs=[
      @pattern.PatternDoc::pure(id=pid("stack-left"), value=n(3)),
      @pattern.PatternDoc::pure(id=pid("stack-right"), value=n(4)),
    ])
  })
  let stack_events = unwrap_snapshot(() => stack.lower()).query(
    doc_span(0, 1, 1, 1),
  )
  @debug.assert_eq(stack_events.length(), 2)
  assert_pattern_event_path(stack_events[0], ["stack", "stack-left"])
  assert_pattern_event_path(stack_events[1], ["stack", "stack-right"])
}

///|
test "PatternSnapshot::query_sourced_events covers every callback subtrees" {
  let child = unwrap_doc(() => {
    @pattern.PatternDoc::stack(id=pid("every-stack"), docs=[
      @pattern.PatternDoc::pure(id=pid("every-left"), value=n(1)),
      @pattern.PatternDoc::pure(id=pid("every-right"), value=n(2)),
    ])
  })
  let cycles = @time.CycleCount(1)
  let doc = unwrap_doc(() => {
    child.every(
      id=pid("every"),
      n=cycles,
      transformed=child.fast(id=pid("every-fast"), factor=times(2)),
    )
  })
  let events = unwrap_snapshot(() => doc.lower()).query(doc_span(0, 1, 1, 100))
  assert_true(events.length() > 0)
  assert_pattern_event_path(events[0], [
    "every", "every-stack", "every-left", "every-right", "every-fast",
  ])
}

///|
test "PatternSnapshot::query_sourced_events covers jux callback subtrees" {
  let child = unwrap_doc(() => {
    @pattern.PatternDoc::stack(id=pid("jux-stack"), docs=[
      @pattern.PatternDoc::control_atom(
        id=pid("jux-left"),
        key=Note,
        value=60.0,
      ),
      @pattern.PatternDoc::control_atom(
        id=pid("jux-right"),
        key=Note,
        value=67.0,
      ),
    ])
  })
  let doc = unwrap_doc(() => {
    child.jux(
      id=pid("jux"),
      transformed=child.fast(id=pid("jux-fast"), factor=times(2)),
    )
  })
  let events = unwrap_snapshot(() => doc.lower()).query(doc_span(0, 1, 1, 100))
  assert_true(events.length() > 0)
  assert_pattern_event_path(events[0], [
    "jux", "jux-stack", "jux-left", "jux-right", "jux-fast",
  ])
}

///|
test "PatternSnapshot::query_sourced_events covers merge_control inputs" {
  let left = @pattern.PatternDoc::control_atom(
    id=pid("merge-left"),
    key=Note,
    value=60.0,
  )
  let right = @pattern.PatternDoc::control_atom(
    id=pid("merge-right"),
    key=LowpassCutoff,
    value=800.0,
  )
  let doc = unwrap_doc(() => {
    @pattern.PatternDoc::merge_control(id=pid("merge"), left~, right~)
  })
  let events = unwrap_snapshot(() => doc.lower()).query(doc_span(0, 1, 1, 100))
  @debug.assert_eq(events.length(), 1)
  assert_pattern_event_path(events[0], ["merge", "merge-left", "merge-right"])
  assert_true(events[0].event().value.get(Note) == Some(60.0))
  assert_true(events[0].event().value.get(LowpassCutoff) == Some(800.0))
}

///|
test "PatternDoc edit preserves ids and changes lowered future events" {
  let doc = unwrap_doc(() => {
    @pattern.PatternDoc::pure(id=pid("leaf"), value=n(1)).fast(
      id=pid("fast"),
      factor=times(2),
    )
  })
  let edited = unwrap_doc(() => {
    doc.replace_with_pure(id=pid("leaf"), value=n(2))
  })
  inspect(edited.root().value(), content="fast")
  inspect(edited.revision().value(), content="2")
  assert_true(edited.contains_node(pid("leaf")))
  let events = unwrap_snapshot(() => edited.lower())
    .pat()
    .query(doc_span(0, 1, 1, 1))
  inspect(events.length(), content="2")
  @debug.assert_eq(events[0].value, n(2))
  @debug.assert_eq(events[1].value, n(2))
}

///|
test "PatternDoc snapshot remains stable after document edit" {
  let doc = @pattern.PatternDoc::pure(id=pid("leaf"), value=n(1))
  let snapshot = unwrap_snapshot(() => doc.lower())
  let edited = unwrap_doc(() => {
    doc.replace_with_pure(id=pid("leaf"), value=n(2))
  })
  let old_events = snapshot.pat().query(doc_span(0, 1, 1, 1))
  let new_events = unwrap_snapshot(() => edited.lower())
    .pat()
    .query(doc_span(0, 1, 1, 1))
  @debug.assert_eq(old_events[0].value, n(1))
  @debug.assert_eq(new_events[0].value, n(2))
}

///|
test "PatternDoc node revisions invalidate ancestors but not siblings" {
  let left = @pattern.PatternDoc::pure(id=pid("left"), value=n(1))
  let right = @pattern.PatternDoc::pure(id=pid("right"), value=n(2))
  let base = unwrap_doc(() => {
    @pattern.PatternDoc::sequence(id=pid("seq"), docs=[left, right])
  })
  let edited = unwrap_doc(() => {
    base.replace_with_pure(id=pid("left"), value=n(3))
  })
  let base_left = unwrap_revision(() => base.node_revision(pid("left")))
  let edited_left = unwrap_revision(() => edited.node_revision(pid("left")))
  let base_right = unwrap_revision(() => base.node_revision(pid("right")))
  let edited_right = unwrap_revision(() => edited.node_revision(pid("right")))
  let base_root = unwrap_revision(() => base.node_revision(pid("seq")))
  let edited_root = unwrap_revision(() => edited.node_revision(pid("seq")))
  assert_true(base_left != edited_left)
  assert_true(base_right == edited_right)
  assert_true(base_root != edited_root)
}

///|
test "PatternLoweringCache reuses unchanged child after pattern edit" {
  let left = @pattern.PatternDoc::pure(id=pid("left"), value=n(1))
  let right = @pattern.PatternDoc::pure(id=pid("right"), value=n(2))
  let base = unwrap_doc(() => {
    @pattern.PatternDoc::sequence(id=pid("seq"), docs=[left, right])
  })
  let cache : @pattern.PatternLoweringCache[@pattern.ControlMap] = PatternLoweringCache()
  ignore(unwrap_snapshot(() => base.lower_with_cache(cache)))
  inspect(cache.hit_count(), content="0")
  inspect(cache.miss_count(), content="3")
  inspect(cache.entry_count(), content="3")
  let edited_left = unwrap_doc(() => {
    left.replace_with_pure(id=pid("left"), value=n(3))
  })
  let edited = unwrap_doc(() => {
    @pattern.PatternDoc::sequence(id=pid("seq"), docs=[edited_left, right])
  })
  cache.reset_stats()
  let snapshot = unwrap_snapshot(() => edited.lower_with_cache(cache))
  let events = snapshot.pat().query(doc_span(0, 1, 1, 1))
  inspect(events.length(), content="2")
  @debug.assert_eq(events[0].value, n(3))
  @debug.assert_eq(events[1].value, n(2))
  inspect(cache.hit_count(), content="1")
  inspect(cache.miss_count(), content="2")
  inspect(cache.entry_count(), content="5")
  cache.reset_stats()
  ignore(unwrap_snapshot(() => edited.lower_with_cache(cache)))
  inspect(cache.hit_count(), content="1")
  inspect(cache.miss_count(), content="0")
}

///|
test "PatternLoweringCache does not reuse fresh doc with same id and revision" {
  let first = @pattern.PatternDoc::pure(id=pid("leaf"), value=n(1))
  let second = @pattern.PatternDoc::pure(id=pid("leaf"), value=n(2))
  let cache : @pattern.PatternLoweringCache[@pattern.ControlMap] = PatternLoweringCache()
  let first_snapshot = unwrap_snapshot(() => first.lower_with_cache(cache))
  @debug.assert_eq(
    first_snapshot.pat().query(doc_span(0, 1, 1, 1))[0].value,
    n(1),
  )
  cache.reset_stats()
  let second_snapshot = unwrap_snapshot(() => second.lower_with_cache(cache))
  @debug.assert_eq(
    second_snapshot.pat().query(doc_span(0, 1, 1, 1))[0].value,
    n(2),
  )
  inspect(cache.hit_count(), content="0")
  inspect(cache.miss_count(), content="1")
  inspect(cache.entry_count(), content="2")
}

///|
test "PatternLoweringCache does not reuse divergent replacements" {
  @cqc.check(
    (c : DivergentReplacementCase) => {
      let base_r = c.base_r.0
      let v1 = c.v1.0
      let v2 = c.v2.0
      let left = @pattern.PatternDoc::pure(id=pid("left"), value=n(1))
      let right = @pattern.PatternDoc::pure(id=pid("right"), value=n(base_r))
      let base = unwrap_doc(() => {
        @pattern.PatternDoc::sequence(id=pid("seq"), docs=[left, right])
      })
      let first = unwrap_doc(() => {
        base.replace_with_pure(id=pid("left"), value=n(v1))
      })
      let second = unwrap_doc(() => {
        base.replace_with_pure(id=pid("left"), value=n(v2))
      })
      let cache : @pattern.PatternLoweringCache[@pattern.ControlMap] = PatternLoweringCache()
      let first_events = unwrap_snapshot(() => first.lower_with_cache(cache))
        .pat()
        .query(doc_span(0, 1, 1, 1))
      @debug.assert_eq(first_events[0].value, n(v1))
      @debug.assert_eq(first_events[1].value, n(base_r))
      cache.reset_stats()
      let second_events = unwrap_snapshot(() => second.lower_with_cache(cache))
        .pat()
        .query(doc_span(0, 1, 1, 1))
      @debug.assert_eq(second_events[0].value, n(v2))
      @debug.assert_eq(second_events[1].value, n(base_r))
      assert_eq(cache.hit_count(), 1)
      assert_eq(cache.miss_count(), 2)
      assert_eq(cache.entry_count(), 5)
      true
    },
    count=40,
  )
}

///|
test "PatternDoc::sequence combines child documents" {
  let a = @pattern.PatternDoc::pure(id=pid("a"), value=n(1))
  let b = @pattern.PatternDoc::pure(id=pid("b"), value=n(2))
  let doc = unwrap_doc(() => {
    @pattern.PatternDoc::sequence(id=pid("seq"), docs=[a, b])
  })
  inspect(doc.node_count(), content="3")
  inspect(doc.root().value(), content="seq")
  inspect(doc.revision().value(), content="1")
  let events = unwrap_snapshot(() => doc.lower())
    .pat()
    .query(doc_span(0, 1, 1, 1))
  inspect(events.length(), content="2")
  @debug.assert_eq(events[0].value, n(1))
  @debug.assert_eq(events[1].value, n(2))
}

///|
test "PatternDoc::stack combines child documents in parallel" {
  let a = @pattern.PatternDoc::pure(id=pid("a"), value=n(1))
  let b = @pattern.PatternDoc::pure(id=pid("b"), value=n(2))
  let doc = unwrap_doc(() => {
    @pattern.PatternDoc::stack(id=pid("stack"), docs=[a, b])
  })
  inspect(doc.revision().value(), content="1")
  let events = unwrap_snapshot(() => doc.lower())
    .pat()
    .query(doc_span(0, 1, 1, 1))
  inspect(events.length(), content="2")
  @debug.assert_eq(events[0].value, n(1))
  @debug.assert_eq(events[1].value, n(2))
}

///|
test "PatternDoc aggregate revisions preserve child edits" {
  let base_child = @pattern.PatternDoc::pure(id=pid("leaf"), value=n(1))
  let edited_child = unwrap_doc(() => {
    base_child.replace_with_pure(id=pid("leaf"), value=n(2))
  })
  let base = unwrap_doc(() => {
    @pattern.PatternDoc::sequence(id=pid("seq"), docs=[base_child])
  })
  let edited = unwrap_doc(() => {
    @pattern.PatternDoc::sequence(id=pid("seq"), docs=[edited_child])
  })
  inspect(base.revision().value(), content="1")
  inspect(edited.revision().value(), content="2")
  @debug.assert_eq(
    unwrap_snapshot(() => edited.lower()).pat().query(doc_span(0, 1, 1, 1))[0].value,
    n(2),
  )
}

///|
test "prop: aggregate sequence revision advances with child revisions" {
  @qc.quick_check_fn(
    fn(raw : Int32) {
      let base_child = @pattern.PatternDoc::pure(id=pid("leaf"), value=n(1))
      let edited_child = edited_leaf_doc(raw, 2)
      let base = unwrap_doc(() => {
        @pattern.PatternDoc::sequence(id=pid("seq"), docs=[base_child])
      })
      let edited = unwrap_doc(() => {
        @pattern.PatternDoc::sequence(id=pid("seq"), docs=[edited_child])
      })
      edited.revision().value() > base.revision().value() &&
      edited.revision().value() == edited_child.revision().value() + 1L
    },
    max_success=50,
  )
}

///|
test "prop: aggregate stack revision advances with child revisions" {
  @qc.quick_check_fn(
    fn(raw : Int32) {
      let base_child = @pattern.PatternDoc::pure(id=pid("leaf"), value=n(1))
      let edited_child = edited_leaf_doc(raw, 2)
      let base = unwrap_doc(() => {
        @pattern.PatternDoc::stack(id=pid("stack"), docs=[base_child])
      })
      let edited = unwrap_doc(() => {
        @pattern.PatternDoc::stack(id=pid("stack"), docs=[edited_child])
      })
      edited.revision().value() > base.revision().value() &&
      edited.revision().value() == edited_child.revision().value() + 1L
    },
    max_success=50,
  )
}

///|
test "PatternDoc aggregate revisions distinguish shifted child revisions" {
  @feat.small_check_error(
    (c : ShiftedRevisionCase) => {
      let shift = c.shift
      let base = c.base
      let first = unwrap_doc(() => {
        @pattern.PatternDoc::sequence(id=pid("seq"), docs=[
          revisioned_leaf_doc("left", base, 1),
          revisioned_leaf_doc("right", base, 20),
        ])
      })
      let second = unwrap_doc(() => {
        @pattern.PatternDoc::sequence(id=pid("seq"), docs=[
          revisioned_leaf_doc("left", base + shift, 1),
          revisioned_leaf_doc("right", base - shift, 20),
        ])
      })
      assert_true(first.revision() != second.revision())
      let first_events = unwrap_snapshot(() => first.lower())
        .pat()
        .query(doc_span(0, 1, 1, 1))
      let second_events = unwrap_snapshot(() => second.lower())
        .pat()
        .query(doc_span(0, 1, 1, 1))
      assert_true(first_events[0].value != second_events[0].value)
    },
    max_size=16,
  )
}

///|
test "prop: aggregate sequence revisions distinguish child revision vectors" {
  @qc.quick_check_fn(
    fn(raw : (Int32, Int32, Int32, Int32)) {
      let (raw_left_a, raw_right_a, raw_left_b, raw_right_b) = raw
      let left_a = raw_left_a.abs() % 8
      let right_a = raw_right_a.abs() % 8
      let left_b = raw_left_b.abs() % 8
      let right_b = raw_right_b.abs() % 8
      let first = unwrap_doc(() => {
        @pattern.PatternDoc::sequence(id=pid("seq"), docs=[
          revisioned_leaf_doc("left", left_a, 10),
          revisioned_leaf_doc("right", right_a, 20),
        ])
      })
      let second = unwrap_doc(() => {
        @pattern.PatternDoc::sequence(id=pid("seq"), docs=[
          revisioned_leaf_doc("left", left_b, 10),
          revisioned_leaf_doc("right", right_b, 20),
        ])
      })
      if left_a == left_b && right_a == right_b {
        first.revision() == second.revision()
      } else {
        first.revision() != second.revision()
      }
    },
    max_success=50,
  )
}

///|
test "PatternDoc::with_root selects an existing stable node" {
  let doc = unwrap_doc(() => {
    @pattern.PatternDoc::pure(id=pid("leaf"), value=n(1)).fast(
      id=pid("fast"),
      factor=times(2),
    )
  })
  let rerooted = unwrap_doc(() => doc.with_root(root=pid("leaf")))
  inspect(rerooted.root().value(), content="leaf")
  inspect(rerooted.revision().value(), content="2")
  let events = unwrap_snapshot(() => rerooted.lower())
    .pat()
    .query(doc_span(0, 1, 1, 1))
  inspect(events.length(), content="1")
}

///|
test "PatternDoc::slow and rev lower through runtime combinators" {
  let doc = unwrap_doc(() => {
    @pattern.PatternDoc::pure(id=pid("leaf"), value=n(1)).slow(
      id=pid("slow"),
      factor=times(2),
    )
  })
  let revved = unwrap_doc(() => doc.rev(id=pid("rev")))
  inspect(revved.root().value(), content="rev")
  inspect(revved.revision().value(), content="2")
  let events = unwrap_snapshot(() => revved.lower())
    .pat()
    .query(doc_span(0, 1, 1, 1))
  inspect(events.length(), content="1")
}

///|
test "PatternDoc::filter_map lowers through runtime combinator" {
  @feat.small_check_error(
    (note : FilterMapNote) => {
      let v = note.0
      let doc = unwrap_doc(() => {
        @pattern.PatternDoc::pure(id=pid("leaf"), value=n(v)).filter_map(
          id=pid("filter"),
          f=fn(value) {
            if value.get(Note) is Some(note) && note > 1.0 {
              Some(value.set(Note, note * 10.0))
            } else {
              None
            }
          },
        )
      })
      assert_eq(doc.revision().value(), 1L)
      let events = unwrap_snapshot(() => doc.lower())
        .pat()
        .query(doc_span(0, 1, 1, 1))
      if v > 1 {
        assert_eq(events.length(), 1)
        @debug.assert_eq(events[0].value, n(v * 10))
      } else {
        assert_eq(events.length(), 0)
      }
    },
    max_size=10,
  )
}

///|
test "PatternDoc::euclid lowers through runtime combinator" {
  @cqc.check(
    (c : EuclidRhythmCase) => {
      let steps = c.steps
      let pulses = c.pulses
      let doc = unwrap_doc(() => {
        @pattern.PatternDoc::pure(id=pid("leaf"), value=n(1)).euclid(
          id=pid("euclid"),
          rhythm=rhythm(pulses, steps),
        )
      })
      assert_eq(doc.revision().value(), 1L)
      let events = unwrap_snapshot(() => doc.lower())
        .pat()
        .query(doc_span(0, 1, 1, 1))
      assert_eq(events.length(), pulses)
      true
    },
    count=40,
  )
}

///|
test "PatternDoc::degrade_by lowers through runtime combinator" {
  @cqc.check(
    (input : (Int32, Bool)) => {
      let drop_all = input.1
      let doc = unwrap_doc(() => {
        @pattern.PatternDoc::pure(id=pid("leaf"), value=n(1)).degrade_by(
          id=pid("drop"),
          p=chance(if drop_all { 1.0 } else { 0.0 }),
          seed=input.0,
        )
      })
      assert_eq(doc.revision().value(), 1L)
      let events = unwrap_snapshot(() => doc.lower())
        .pat()
        .query(doc_span(0, 1, 1, 1))
      assert_eq(events.length(), if drop_all { 0 } else { 1 })
      true
    },
    count=40,
  )
}

///|
test "PatternDoc::every lowers through runtime combinator" {
  @feat.small_check_error(
    (c : EveryFastCase) => {
      let n_cycles = c.n_cycles
      let factor = c.factor
      let n_cc = @time.CycleCount(n_cycles)
      let doc = unwrap_doc(() => {
        let leaf = @pattern.PatternDoc::pure(id=pid("leaf"), value=n(1))
        leaf.every(
          id=pid("every"),
          n=n_cc,
          transformed=leaf.fast(
            id=pid("every-fast"),
            factor=times(factor.to_int64()),
          ),
        )
      })
      assert_eq(doc.revision().value(), 2L)
      let events = unwrap_snapshot(() => doc.lower())
        .pat()
        .query(doc_span(0, 1, n_cycles, 1))
      assert_eq(events.length(), factor + (n_cycles - 1))
    },
    max_size=12,
  )
}

///|
test "PatternDoc::jux lowers through control-map runtime combinator" {
  @feat.small_check_error(
    (step_count : JuxStepCount) => {
      let count = step_count.0
      let docs = Array::makei(count, i => {
        @pattern.PatternDoc::control_atom(
          id=pid("step_\{i}"),
          key=Note,
          value=(36 + i).to_double(),
        )
      })
      let doc = unwrap_doc(() => {
        @pattern.PatternDoc::sequence(id=pid("sound"), docs~)
      })
      let juxed = unwrap_doc(() => {
        doc.jux(id=pid("jux"), transformed=doc.rev(id=pid("jux-rev")))
      })
      assert_true(juxed.revision().value() > doc.revision().value())
      let events = unwrap_snapshot(() => juxed.lower())
        .pat()
        .query(doc_span(0, 1, 1, 1))
      assert_eq(events.length(), count * 2)
      let mut pan_neg1 = 0
      let mut pan_pos1 = 0
      for event in events {
        match event.value.get(Pan) {
          Some(-1.0) => pan_neg1 += 1
          Some(1.0) => pan_pos1 += 1
          _ => ()
        }
      }
      assert_eq(pan_neg1, count)
      assert_eq(pan_pos1, count)
    },
    max_size=5,
  )
}

///|
test "PatternDoc::merge_control lowers through control-map runtime combinator" {
  @cqc.check(
    (c : MergeControlCase) => {
      let note_val = c.note_val.0
      let gain_val = c.gain_val.0
      let note_doc = @pattern.PatternDoc::control_atom(
        id=pid("note"),
        key=Note,
        value=note_val,
      )
      let gain_doc = @pattern.PatternDoc::control_atom(
        id=pid("gain"),
        key=Gain,
        value=gain_val,
      )
      let merged = unwrap_doc(() => {
        @pattern.PatternDoc::merge_control(
          id=pid("merge"),
          left=note_doc,
          right=gain_doc,
        )
      })
      assert_eq(merged.revision().value(), 1L)
      let events = unwrap_snapshot(() => merged.lower())
        .pat()
        .query(doc_span(0, 1, 1, 1))
      assert_eq(events.length(), 1)
      assert_true(events[0].value.get(Note) == Some(note_val))
      assert_true(events[0].value.get(Gain) == Some(gain_val))
      true
    },
    count=40,
  )
}

///|
test "PatternDoc::merge_control revision changes when lower-revision input changes" {
  @feat.small_check_error(
    (c : MergeControlEditCase) => {
      let left_edits = c.left_edits
      let gain_val = c.gain_val
      let mut note_doc = @pattern.PatternDoc::control_atom(
        id=pid("note"),
        key=Note,
        value=60.0,
      )
      for i in 1..<=left_edits {
        note_doc = unwrap_doc(() => {
          note_doc.replace_with_pure(
            id=pid("note"),
            value=@pattern.ControlMap::single(Note, (60 + i).to_double()),
          )
        })
      }
      let gain_doc = @pattern.PatternDoc::pure(
        id=pid("gain"),
        value=@pattern.ControlMap::single(Gain, 0.5),
      )
      let edited_gain_doc = unwrap_doc(() => {
        gain_doc.replace_with_pure(
          id=pid("gain"),
          value=@pattern.ControlMap::single(Gain, gain_val),
        )
      })
      let base = unwrap_doc(() => {
        @pattern.PatternDoc::merge_control(
          id=pid("merge"),
          left=note_doc,
          right=gain_doc,
        )
      })
      let edited = unwrap_doc(() => {
        @pattern.PatternDoc::merge_control(
          id=pid("merge"),
          left=note_doc,
          right=edited_gain_doc,
        )
      })
      assert_true(base.revision() != edited.revision())
      let events = unwrap_snapshot(() => edited.lower())
        .pat()
        .query(doc_span(0, 1, 1, 1))
      assert_true(events[0].value.get(Gain) == Some(gain_val))
    },
    max_size=45,
  )
}

///|
test "PatternDoc rejects duplicate node ids" {
  let doc = @pattern.PatternDoc::pure(id=pid("leaf"), value=n(1))
  try doc.fast(id=pid("leaf"), factor=times(2)) catch {
    @pattern.PatternDocError::DuplicateNodeId("leaf") => ()
    _ => abort("expected duplicate node id")
  } noraise {
    _ => abort("expected duplicate node id")
  }
}

///|
test "PatternDoc rejects duplicate ids across combined docs" {
  let a = @pattern.PatternDoc::pure(id=pid("leaf"), value=n(1))
  let b = @pattern.PatternDoc::pure(id=pid("leaf"), value=n(2))
  try @pattern.PatternDoc::sequence(id=pid("seq"), docs=[a, b]) catch {
    @pattern.PatternDocError::DuplicateNodeId("leaf") => ()
    _ => abort("expected duplicate node id")
  } noraise {
    _ => abort("expected duplicate node id")
  }
}

///|
test "PatternDoc rejects missing edit target" {
  let doc = @pattern.PatternDoc::pure(id=pid("leaf"), value=n(1))
  try doc.replace_with_silence(id=pid("missing")) catch {
    @pattern.PatternDocError::MissingNode("missing") => ()
    _ => abort("expected missing node")
  } noraise {
    _ => abort("expected missing node")
  }
}

///|
test "PatternDoc rejects empty sequence documents" {
  let docs : Array[@pattern.PatternDoc[@pattern.ControlMap]] = []
  try @pattern.PatternDoc::sequence(id=pid("seq"), docs~) catch {
    @pattern.PatternDocError::EmptyPatternDocs => ()
    _ => abort("expected empty pattern docs")
  } noraise {
    _ => abort("expected empty pattern docs")
  }
}

///|
/// A payload that stands for the number `value`, for structural tests.
fn n(value : Int32) -> @pattern.ControlMap {
  @pattern.ControlMap::single(Note, value.to_double())
}

///|
test "merge_values gives a fragment the value at its event's onset" {
  let id = (name : String) => @identity.PatternNodeId::from_string(name)
  let values : @pattern.PatternDoc[Double] = @pattern.PatternDoc::sequence(
    id=id("values"),
    docs=[
      @pattern.PatternDoc::pure(id=id("first"), value=0.25),
      @pattern.PatternDoc::pure(id=id("second"), value=0.75),
    ],
  )
  let merged = @pattern.PatternDoc::merge_values(
    id=id("merged"),
    left=@pattern.PatternDoc::pure(
      id=id("note"),
      value=@pattern.ControlMap::empty(),
    ),
    right=values,
    apply=(controls, gain) => controls.set(Gain, gain),
  ).lower()
  // The whole event starts at 0; its second half still reads 0.25.
  let later = merged
    .pat()
    .query(@time.Span(@time.Rational(1L, 2L), @time.Rational::from_int(1)))
  @debug.assert_eq(later.map(event => event.value.get(Gain)), [Some(0.25)])
  let next = merged
    .pat()
    .query(@time.Span(@time.Rational::from_int(1), @time.Rational(3L, 2L)))
  @debug.assert_eq(next.map(event => event.value.get(Gain)), [Some(0.25)])
}

///|
test "merge_values reads a late fragment's onset value over no more than the query" {
  let id = (name : String) => @identity.PatternNodeId::from_string(name)
  let visited = Ref(0)
  let provider = @pattern.PatternDoc::control_atom(
      id=id("values"),
      key=Gain,
      value=0.25,
    )
    .fast(id=id("dense"), factor=times(90))
    .filter_map(id=id("count"), f=value => {
      visited.val += 1
      Some(value)
    })
  let merged = @pattern.PatternDoc::merge_values(
    id=id("merged"),
    left=@pattern.PatternDoc::pure(
      id=id("note"),
      value=@pattern.ControlMap::empty(),
    ).slow(id=id("long"), factor=times(4096)),
    right=provider,
    apply=(controls, gain) => controls.set(Gain, gain.get(Gain).unwrap()),
  ).lower()
  @cqc.check(
    (c : LateFragmentQueryCase) => {
      let cycle = c.cycle.0
      let slot = c.slot.0
      visited.val = 0
      let start = @time.Rational(cycle * 90L + slot, 90L)
      let later = merged
        .pat()
        .query(@time.Span(start, start + @time.Rational(1L, 90L)))
      @debug.assert_eq(later.map(event => event.value.get(Gain)), [Some(0.25)])
      @debug.assert_eq(visited.val, 2)
      true
    },
    count=40,
  )
}

///|
test "ControlTrace::change_end and tail_period track one-shot spans through transforms" {
  let id = pid
  let atom = try! atom_id(1L)
  let ramp_f = (time : @pattern.SignalTime) => {
    let t = time.to_double()
    if t <= 0.0 {
      0.0
    } else if t >= 1.0 {
      1.0
    } else {
      t
    }
  }
  let note = @pattern.PatternDoc::atom(
    id=id("note"),
    source_atom=try! atom_id(2L),
    value=@pattern.ControlMap::empty(),
  )
  let trace_of = (doc : @pattern.PatternDoc[@pattern.ControlMap]) => {
    (try! doc.lower_tracked()).control_traces(atom)[0]
  }
  let once = (duration : @time.Rational?) => {
    @pattern.PatternDoc::once(
      id=id("once"),
      key=Gain,
      f=ramp_f,
      signature="ramp",
      duration~,
      source=Some(atom),
    )
  }
  let with_ctrl = (ctrl : @pattern.PatternDoc[@pattern.ControlMap]) => {
    try! @pattern.PatternDoc::merge_control(
      id=id("merge"),
      left=note,
      right=ctrl,
    )
  }
  // Default duration is 1 cycle; slow/fast/rev transform it.
  let base = trace_of(with_ctrl(once(Some(@time.Rational::from_int(1)))))
  @debug.assert_eq(base.period(), None)
  @debug.assert_eq(base.change_end(), Some(@time.Rational::from_int(1)))
  @debug.assert_eq(base.tail_period(), None)

  let slowed = trace_of(
    with_ctrl(
      once(Some(@time.Rational::from_int(1))).slow(
        id=id("slow4"),
        factor=TimeScale(@time.Rational::from_int(4)),
      ),
    ),
  )
  @debug.assert_eq(slowed.change_end(), Some(@time.Rational::from_int(4)))
  @debug.assert_eq(slowed.tail_period(), None)

  let fasted = trace_of(
    with_ctrl(
      once(Some(@time.Rational::from_int(1))).fast(
        id=id("fast2"),
        factor=TimeScale(@time.Rational::from_int(2)),
      ),
    ),
  )
  @debug.assert_eq(fasted.change_end(), Some(@time.Rational(1L, 2L)))

  // Custom fractional duration and unbounded (None) duration.
  let custom = trace_of(with_ctrl(once(Some(@time.Rational(5L, 2L)))))
  @debug.assert_eq(custom.change_end(), Some(@time.Rational(5L, 2L)))

  let unbounded = trace_of(with_ctrl(once(None)))
  @debug.assert_eq(unbounded.period(), None)
  @debug.assert_eq(unbounded.change_end(), None)
  @debug.assert_eq(unbounded.tail_period(), None)

  // A one-shot reads its age, which rev does not mirror.
  let rev_fast = trace_of(
    with_ctrl(
      once(Some(@time.Rational::from_int(1))).fast(
        id=id("fast2"),
        factor=TimeScale(@time.Rational::from_int(2)),
      ),
    ).rev(id=id("rev")),
  )
  @debug.assert_eq(rev_fast.change_end(), Some(@time.Rational(1L, 2L)))

  let rev_frac = trace_of(
    with_ctrl(once(Some(@time.Rational(5L, 2L)))).rev(id=id("rev")),
  )
  @debug.assert_eq(rev_frac.change_end(), Some(@time.Rational(5L, 2L)))

  // Placement shifts: late, early, early past end, and composed shifts.
  let late = slowed.placed(
    @pattern.Placement(origin=@time.Rational::from_int(2)),
  )
  @debug.assert_eq(late.change_end(), Some(@time.Rational::from_int(6)))

  let early = slowed.placed(
    @pattern.Placement(origin=@time.Rational::from_int(-1)),
  )
  @debug.assert_eq(early.change_end(), Some(@time.Rational::from_int(3)))

  let past_end = slowed.placed(
    @pattern.Placement(origin=@time.Rational::from_int(-5)),
  )
  @debug.assert_eq(past_end.change_end(), Some(@time.Rational::from_int(0)))

  // Composed shift: early by 2 then late by 3 shifts a 1-cycle ramp to [1, 2].
  let composed = base
    .placed(@pattern.Placement(origin=@time.Rational::from_int(-2)))
    .placed(@pattern.Placement(origin=@time.Rational::from_int(3)))
  @debug.assert_eq(composed.change_end(), Some(@time.Rational::from_int(2)))

  // Delayed entry via snapshot.entered shifts the change end by delay.
  let delayed_snap = (try! with_ctrl(
    once(Some(@time.Rational::from_int(1))).slow(
      id=id("slow4"),
      factor=TimeScale(@time.Rational::from_int(4)),
    ),
  ).lower_tracked()).entered(@time.Rational::from_int(2))
  @debug.assert_eq(
    delayed_snap.control_traces(atom)[0].change_end(),
    Some(@time.Rational::from_int(6)),
  )
  assert_true(
    delayed_snap.repeat().settles is At(end) &&
    end == @time.Rational::from_int(6),
  )

  // Combined with a periodic signal: change_end + tail_period.
  let periodic_ctrl = @pattern.PatternDoc::continuous(
    id=id("saw"),
    key=Gain,
    f=t => t.phase.to_double(),
    signature="saw",
    period=Some(Period(@time.Rational::from_int(2))),
  )
  let mixed_doc = try! @pattern.PatternDoc::merge_control(
    id=id("outer"),
    left=try! @pattern.PatternDoc::merge_control(
      id=id("inner"),
      left=note,
      right=periodic_ctrl,
    ),
    right=once(Some(@time.Rational::from_int(1))).slow(
      id=id("slow4"),
      factor=TimeScale(@time.Rational::from_int(4)),
    ),
  )
  let mixed_traces = (try! mixed_doc.lower_tracked()).control_traces(atom)
  @debug.assert_eq(mixed_traces.length(), 2)
  let mixed = mixed_traces[1]
  @debug.assert_eq(mixed.period(), None)
  @debug.assert_eq(mixed.change_end(), Some(@time.Rational::from_int(4)))
  @debug.assert_eq(
    mixed.tail_period(),
    Some(@pattern.Period(@time.Rational::from_int(2))),
  )

  // A one-shot that never ends leaves no tail to repeat.
  let endless_doc = try! @pattern.PatternDoc::merge_control(
    id=id("outer"),
    left=try! @pattern.PatternDoc::merge_control(
      id=id("inner"),
      left=note,
      right=periodic_ctrl,
    ),
    right=once(None),
  )
  let endless = (try! endless_doc.lower_tracked()).control_traces(atom)[1]
  @debug.assert_eq(endless.change_end(), None)
  @debug.assert_eq(endless.tail_period(), None)

  // Purely periodic signal has no change_end.
  let pure_periodic = trace_of(
    with_ctrl(
      @pattern.PatternDoc::continuous(
        id=id("saw_src"),
        key=Gain,
        f=t => t.phase.to_double(),
        signature="saw",
        period=Some(Period(@time.Rational::from_int(4))),
        source=Some(atom),
      ),
    ),
  )
  @debug.assert_eq(
    pure_periodic.period(),
    Some(@pattern.Period(@time.Rational::from_int(4))),
  )
  @debug.assert_eq(pure_periodic.change_end(), None)
  @debug.assert_eq(
    pure_periodic.tail_period(),
    Some(@pattern.Period(@time.Rational::from_int(4))),
  )
  // Negative ends through rev and sequence stay exact under outer late shifts.
  let rev_early_late = (try! with_ctrl(once(Some(@time.Rational::from_int(1))))
  .rev(id=id("rev_neg"))
  .lower_tracked())
  .entered(@time.Rational::from_int(-2))
  .control_traces(atom)[0].placed(
    @pattern.Placement(origin=@time.Rational::from_int(3)),
  )
  @debug.assert_eq(
    rev_early_late.change_end(),
    Some(@time.Rational::from_int(2)),
  )

  let rev_frac_neg_late = (try! with_ctrl(once(Some(@time.Rational(1L, 2L))))
  .rev(id=id("rev_frac_neg"))
  .lower_tracked())
  .entered(@time.Rational::from_int(-2))
  .control_traces(atom)[0].placed(
    @pattern.Placement(origin=@time.Rational::from_int(3)),
  )
  @debug.assert_eq(rev_frac_neg_late.change_end(), Some(@time.Rational(3L, 2L)))

  let note2 = @pattern.PatternDoc::atom(
    id=id("note2"),
    source_atom=try! atom_id(3L),
    value=@pattern.ControlMap::empty(),
  )
  let seq_early_late = (try! (try! @pattern.PatternDoc::sequence(
    id=id("seq_neg"),
    docs=[with_ctrl(once(Some(@time.Rational::from_int(1)))), note2],
  )).lower_tracked())
  .entered(@time.Rational::from_int(-5))
  .control_traces(atom)[0].placed(
    @pattern.Placement(origin=@time.Rational::from_int(6)),
  )
  @debug.assert_eq(
    seq_early_late.change_end(),
    Some(@time.Rational::from_int(2)),
  )

  // Every exceeding MAX_PERIOD is unbounded for both period and tail_period.
  let huge_base = with_ctrl(once(Some(@time.Rational::from_int(1))))
  let huge_every = trace_of(
    huge_base.every(
      id=id("huge_every"),
      n=@time.CycleCount(2000),
      transformed=huge_base.fast(
        id=id("huge_every_fast"),
        factor=TimeScale(@time.Rational::from_int(2)),
      ),
    ),
  )
  @debug.assert_eq(huge_every.period(), None)
  @debug.assert_eq(huge_every.change_end(), None)
  @debug.assert_eq(huge_every.tail_period(), None)
}

///|
test "PatternDoc::every supports arbitrary transformed branch including MergeControl" {
  let base = @pattern.PatternDoc::atom(
    id=pid("every-gen-base"),
    source_atom=try! @identity.SourceAtomId(@identity.SourceEpoch(1L), 101L),
    value=@pattern.ControlMap::empty().set(Note, 60.0),
  )
  let filter_doc = @pattern.PatternDoc::pure(
    id=pid("every-gen-lpf-val"),
    value=@pattern.ControlMap::empty().set(LowpassCutoff, 800.0),
  )
  let filtered = @pattern.PatternDoc::merge_control(
    id=pid("every-gen-lpf"),
    left=base,
    right=filter_doc,
  )
  let doc = base.every(
    id=pid("every-gen-root"),
    n=cycle_count(2),
    transformed=filtered,
  )
  let snap = doc.lower_tracked()
  // Cycle 0: transformed branch active (LowpassCutoff = 800)
  let c0 = snap.query(doc_span(0, 1, 1, 1))
  assert_eq(c0.length(), 1)
  assert_eq(c0[0].controls().value(LowpassCutoff).get(), Some(800.0))
  // Cycle 1: plain branch active (LowpassCutoff absent)
  let c1 = snap.query(doc_span(1, 1, 2, 1))
  assert_eq(c1.length(), 1)
  assert_eq(c1[0].controls().value(LowpassCutoff).get(), None)
}

///|
test "PatternDoc::merge_control_right drives structure from right, keeps rests and stacked sources, and preserves left buses" {
  // Stacked left source with a continuous LFO bus on LowpassCutoff
  let left_a = @pattern.PatternDoc::atom(
    id=pid("mcr-a"),
    source_atom=try! @identity.SourceAtomId(@identity.SourceEpoch(1L), 102L),
    value=@pattern.ControlMap::empty().set(Note, 60.0),
  )
  let left_b = @pattern.PatternDoc::atom(
    id=pid("mcr-b"),
    source_atom=try! @identity.SourceAtomId(@identity.SourceEpoch(1L), 103L),
    value=@pattern.ControlMap::empty().set(Note, 67.0),
  )
  let stacked = @pattern.PatternDoc::stack(id=pid("mcr-stack"), docs=[
    left_a, left_b,
  ])
  let lfo = @pattern.PatternDoc::continuous(
    id=pid("mcr-lfo"),
    key=LowpassCutoff,
    f=t => {
      200.0 +
      1800.0 * (0.5 + 0.5 * @math.sin(2.0 * @math.PI * t.phase.to_double()))
    },
    signature="sine(200,2000)",
  )
  let left_with_bus = @pattern.PatternDoc::merge_control(
    id=pid("mcr-left-bus"),
    left=stacked,
    right=lfo,
  )
  // Right structure: [Begin=0.0, silence, Begin=0.5, silence]
  let right = @pattern.PatternDoc::sequence(id=pid("mcr-right"), docs=[
    @pattern.PatternDoc::pure(
      id=pid("mcr-r0"),
      value=@pattern.ControlMap::empty().set(Begin, 0.0).set(End, 0.25),
    ),
    @pattern.PatternDoc::silence(id=pid("mcr-r1")),
    @pattern.PatternDoc::pure(
      id=pid("mcr-r2"),
      value=@pattern.ControlMap::empty().set(Begin, 0.5).set(End, 0.75),
    ),
    @pattern.PatternDoc::silence(id=pid("mcr-r3")),
  ])
  let merged = @pattern.PatternDoc::merge_control_right(
    id=pid("mcr-root"),
    left=left_with_bus,
    right~,
  )
  let snap = merged.lower_tracked()
  let events = snap.query(doc_span(0, 1, 1, 1))
  // 2 active right slots * 2 stacked left events = 4 events
  assert_eq(events.length(), 4)
  // First slot at [0, 1/4) gets Begin=0.0, End=0.25 and still follows LowpassCutoff bus
  assert_eq(events[0].event().whole.unwrap().start, @time.Rational(0L, 1L))
  assert_eq(events[0].event().whole.unwrap().end, @time.Rational(1L, 4L))
  assert_eq(events[0].controls().value(Begin).get(), Some(0.0))
  assert_eq(events[0].controls().value(End).get(), Some(0.25))
  assert_true(events[0].controls().trace(LowpassCutoff) is Some(_))
  // Second active slot at [1/2, 3/4) gets Begin=0.5, End=0.75
  assert_eq(events[2].event().whole.unwrap().start, @time.Rational(1L, 2L))
  assert_eq(events[2].event().whole.unwrap().end, @time.Rational(3L, 4L))
  assert_eq(events[2].controls().value(Begin).get(), Some(0.5))
  assert_eq(events[2].controls().value(End).get(), Some(0.75))
}

///|
#derive(Debug)
priv struct BaseNoteVal(Int32)

///|
impl @cqc.Arbitrary for BaseNoteVal with fn arbitrary(size, rs) {
  @cqc.int_range(1, 40, inclusive=true).map(n => BaseNoteVal(n)).run(size, rs)
}

///|
impl @cqc.Shrink for BaseNoteVal with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 1).map(d => BaseNoteVal(1 + d))
}

///|
#derive(Debug)
priv struct FirstReplVal(Int32)

///|
impl @cqc.Arbitrary for FirstReplVal with fn arbitrary(size, rs) {
  @cqc.int_range(41, 80, inclusive=true).map(n => FirstReplVal(n)).run(size, rs)
}

///|
impl @cqc.Shrink for FirstReplVal with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 41).map(d => FirstReplVal(41 + d))
}

///|
#derive(Debug)
priv struct SecondReplVal(Int32)

///|
impl @cqc.Arbitrary for SecondReplVal with fn arbitrary(size, rs) {
  @cqc.int_range(81, 120, inclusive=true)
  .map(n => SecondReplVal(n))
  .run(size, rs)
}

///|
impl @cqc.Shrink for SecondReplVal with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 81).map(d => SecondReplVal(81 + d))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct DivergentReplacementCase {
  base_r : BaseNoteVal
  v1 : FirstReplVal
  v2 : SecondReplVal
}

///|
#derive(Debug)
priv struct ShiftedRevisionCase {
  shift : Int32
  base : Int32
}

///|
impl @feat.Enumerable for ShiftedRevisionCase with fn enumerate() {
  let cases : Array[ShiftedRevisionCase] = []
  for shift in 1..<=4 {
    for extra in 0..<4 {
      cases.push(ShiftedRevisionCase::{ shift, base: shift + extra, })
    }
  }
  @feat.finite(@list.List(cases))
}

///|
#derive(Debug)
priv struct FilterMapNote(Int32)

///|
impl @feat.Enumerable for FilterMapNote with fn enumerate() {
  @feat.finite(@list.List([ for v in 0..<10 => FilterMapNote(v) ]))
}

///|
#derive(Debug)
priv struct EuclidRhythmCase {
  steps : Int32
  pulses : Int32
}

///|
impl @cqc.Arbitrary for EuclidRhythmCase with fn arbitrary(size, rs) {
  @cqc.int_range(2, 16, inclusive=true)
  .flat_map(steps => {
    @cqc.int_range(1, steps, inclusive=true).map(pulses => EuclidRhythmCase::{
      steps,
      pulses,
    })
  })
  .run(size, rs)
}

///|
impl @cqc.Shrink for EuclidRhythmCase with fn shrink(self) {
  @cqc.Shrink::shrink((self.steps, self.pulses))
  .filter(t => t.0 >= 2 && t.1 >= 1 && t.1 <= t.0)
  .map(t => EuclidRhythmCase::{ steps: t.0, pulses: t.1, })
}

///|
#derive(Debug)
priv struct EveryFastCase {
  n_cycles : Int32
  factor : Int32
}

///|
impl @feat.Enumerable for EveryFastCase with fn enumerate() {
  let cases : Array[EveryFastCase] = []
  for n_cycles in 2..<=5 {
    for factor in 2..<=4 {
      cases.push(EveryFastCase::{ n_cycles, factor, })
    }
  }
  @feat.finite(@list.List(cases))
}

///|
#derive(Debug)
priv struct JuxStepCount(Int32)

///|
impl @feat.Enumerable for JuxStepCount with fn enumerate() {
  @feat.finite(@list.List([ for c in 1..<=5 => JuxStepCount(c) ]))
}

///|
#derive(Debug)
priv struct MergeNoteVal(Double)

///|
impl @cqc.Arbitrary for MergeNoteVal with fn arbitrary(size, rs) {
  @cqc.int_range(36, 83, inclusive=true)
  .map(n => MergeNoteVal(n.to_double()))
  .run(size, rs)
}

///|
impl @cqc.Shrink for MergeNoteVal with fn shrink(self) {
  @cqc.Shrink::shrink(self.0.to_int() - 36).map(d => {
    MergeNoteVal((36 + d).to_double())
  })
}

///|
#derive(Debug)
priv struct MergeGainVal(Double)

///|
impl @cqc.Arbitrary for MergeGainVal with fn arbitrary(size, rs) {
  @cqc.int_range(1, 10, inclusive=true)
  .map(g => MergeGainVal(g.to_double() / 10.0))
  .run(size, rs)
}

///|
impl @cqc.Shrink for MergeGainVal with fn shrink(self) {
  @cqc.Shrink::shrink((self.0 * 10.0).round().to_int() - 1).map(d => {
    MergeGainVal((1 + d).to_double() / 10.0)
  })
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct MergeControlCase {
  note_val : MergeNoteVal
  gain_val : MergeGainVal
}

///|
#derive(Debug)
priv struct MergeControlEditCase {
  left_edits : Int32
  gain_val : Double
}

///|
impl @feat.Enumerable for MergeControlEditCase with fn enumerate() {
  let cases : Array[MergeControlEditCase] = []
  for left_edits in 2..<=6 {
    for g in 1..<=9 {
      cases.push(MergeControlEditCase::{
        left_edits,
        gain_val: g.to_double() / 10.0,
      })
    }
  }
  @feat.finite(@list.List(cases))
}

///|
#derive(Debug)
priv struct LateCycle(Int64)

///|
impl @cqc.Arbitrary for LateCycle with fn arbitrary(size, rs) {
  @cqc.int_range(1, 4090, inclusive=true)
  .map(n => LateCycle(n.to_int64()))
  .run(size, rs)
}

///|
impl @cqc.Shrink for LateCycle with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 1L).map(d => LateCycle(1L + d))
}

///|
#derive(Debug)
priv struct LateSlot(Int64)

///|
impl @cqc.Arbitrary for LateSlot with fn arbitrary(size, rs) {
  @cqc.int_range(0, 89, inclusive=true)
  .map(n => LateSlot(n.to_int64()))
  .run(size, rs)
}

///|
impl @cqc.Shrink for LateSlot with fn shrink(self) {
  @cqc.Shrink::shrink(self.0).map(d => LateSlot(d))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct LateFragmentQueryCase {
  cycle : LateCycle
  slot : LateSlot
}

///|
test "PatternDoc::stack distinguishes repeated shared docs by occurrence" {
  let leaf = @pattern.PatternDoc::pure(id=pid("a"), value=n(1))
  let stacked = @pattern.PatternDoc::stack(id=pid("s"), docs=[leaf, leaf])
  let keys = stacked.lower().pat().entries().map(entry => entry.entry_key())
  assert_eq(keys.length(), 2)
  assert_true(keys[0] != keys[1])
}
