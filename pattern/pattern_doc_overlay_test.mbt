///|
test "overlay regrouping preserves playback keys while retaining source ancestry" {
  let a = @pattern.PatternDoc::pure(id=pid("a"), value=n(1))
  let b = @pattern.PatternDoc::pure(id=pid("b"), value=n(2))
  let c = @pattern.PatternDoc::pure(id=pid("c"), value=n(3))
  let group = @pattern.PatternDoc::stack(id=pid("group"), docs=[a, b])
  let nested = @pattern.PatternDoc::stack(id=pid("nested"), docs=[group, c]).lower()
  let flat = @pattern.PatternDoc::stack(id=pid("flat"), docs=[a, b, c]).lower()
  let arc = doc_span(0, 1, 2, 1)
  @debug.assert_eq(
    nested.pat().query(arc).map(e => (e.whole, e.part, e.value)),
    flat.pat().query(arc).map(e => (e.whole, e.part, e.value)),
  )
  for index in 0..<3 {
    @debug.assert_eq(
      nested.pat().entries()[index].entry_key(),
      flat.pat().entries()[index].entry_key(),
    )
    @debug.assert_eq(
      nested
      .entry(index)
      .unwrap()
      .query(arc)
      .map(e => {
        let raw = e.event()
        (raw.whole, raw.part, raw.value)
      }),
      flat
      .entry(index)
      .unwrap()
      .query(arc)
      .map(e => {
        let raw = e.event()
        (raw.whole, raw.part, raw.value)
      }),
    )
  }
  assert_true(
    nested
    .entry(0)
    .unwrap()
    .query(arc)
    .iter()
    .all(e => e.pattern_nodes().contains(pid("group"))),
  )
  assert_true(
    flat
    .entry(0)
    .unwrap()
    .query(arc)
    .iter()
    .all(e => !e.pattern_nodes().contains(pid("group"))),
  )
}

///|
test "reference identity belongs to the use site rather than its definition" {
  let definition = @pattern.PatternDoc::pure(id=pid("definition"), value=n(7))
  let first = @pattern.PatternDoc::reference(id=pid("first-use"), definition~)
  let second = @pattern.PatternDoc::reference(id=pid("second-use"), definition~)
  let snapshot = @pattern.PatternDoc::stack(id=pid("both"), docs=[first, second]).lower()
  let first_key = snapshot.pat().entries()[0].entry_key()
  let second_key = snapshot.pat().entries()[1].entry_key()
  assert_true(first_key != second_key)
  let arc = doc_span(0, 1, 1, 1)
  @debug.assert_eq(
    snapshot
    .entry(0)
    .unwrap()
    .query(arc)
    .map(e => {
      let raw = e.event()
      (raw.whole, raw.part, raw.value)
    }),
    snapshot
    .entry(1)
    .unwrap()
    .query(arc)
    .map(e => {
      let raw = e.event()
      (raw.whole, raw.part, raw.value)
    }),
  )
  assert_true(
    snapshot.entry(0).unwrap().query(arc)[0]
    .pattern_nodes()
    .contains(pid("first-use")),
  )
  assert_true(
    snapshot.entry(1).unwrap().query(arc)[0]
    .pattern_nodes()
    .contains(pid("second-use")),
  )
  let edited = @pattern.PatternDoc::reference(
    id=pid("first-use"),
    definition=@pattern.PatternDoc::pure(
      id=pid("changed-definition"),
      value=n(8),
    ),
  ).lower()
  @debug.assert_eq(edited.pat().entries()[0].entry_key(), first_key)
  @debug.assert_eq(edited.pat().query(arc).map(event => event.value), [n(8)])
}

///|
test "silence in an overlay does not shift sourced playback entries" {
  let silent : @pattern.PatternDoc[@pattern.ControlMap] = @pattern.PatternDoc::silence(
    id=pid("silent"),
  )
  let audible = @pattern.PatternDoc::pure(id=pid("audible"), value=n(8))
  let snapshot = @pattern.PatternDoc::stack(id=pid("mixed"), docs=[
    silent, audible,
  ]).lower()
  let arc = doc_span(0, 1, 1, 1)
  @debug.assert_eq(snapshot.pat().entries().length(), 1)
  @debug.assert_eq(
    snapshot
    .entry(0)
    .unwrap()
    .query(arc)
    .map(e => {
      let raw = e.event()
      (raw.whole, raw.part, raw.value)
    }),
    snapshot.pat().query(arc).map(e => (e.whole, e.part, e.value)),
  )
  assert_true(snapshot.entry(1) is None)
  assert_true(snapshot.entry(-1) is None)
}
