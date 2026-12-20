///|
test "document control merge preserves material clocks and broad voice scopes" {
  let bass = @pattern.control(Note, 60.0).slow(times(2)).material()
  let lead = @pattern.control(Note, 64.0).fast(times(2)).material()
  let source = @pattern.PatternDoc::stack(id=pid("parts"), docs=[
    @pattern.PatternDoc::control_atom(id=pid("bass-note"), key=Note, value=60.0).slow(
      id=pid("bass"),
      factor=times(2),
    ),
    @pattern.PatternDoc::control_atom(id=pid("lead-note"), key=Note, value=64.0).fast(
      id=pid("lead"),
      factor=times(2),
    ),
  ])
  let controls = @pattern.PatternDoc::control_atom(
    id=pid("gain"),
    key=Gain,
    value=0.0,
  )
  let snapshot = @pattern.PatternDoc::merge_control(
    id=pid("merge"),
    left=source,
    right=controls,
  ).lower()
  let arc = doc_span(1, 4, 3, 4)
  let expected = [
    (Some(doc_span(0, 1, 2, 1)), doc_span(1, 4, 3, 4), Some(60.0), Some(0.0)),
    (Some(doc_span(0, 1, 1, 2)), doc_span(1, 4, 1, 2), Some(64.0), Some(0.0)),
    (Some(doc_span(1, 2, 1, 1)), doc_span(1, 2, 3, 4), Some(64.0), Some(0.0)),
  ]
  @debug.assert_eq(
    snapshot
    .pat()
    .query(arc)
    .map(e => (e.whole, e.part, e.value.get(Note), e.value.get(Gain))),
    expected,
  )
  let scoped = snapshot.query(arc)
  @debug.assert_eq(
    scoped.map(e => {
      let event = e.event()
      (event.whole, event.part, event.value.get(Note), event.value.get(Gain))
    }),
    expected,
  )
  for event in scoped {
    assert_pattern_event_path(event, [
      "merge", "parts", "bass", "bass-note", "lead", "lead-note", "gain",
    ])
  }
  let entries = snapshot.pat().entries()
  @debug.assert_eq(entries.map(p => p.entry_period().map(p => p.cycles())), [
    Some(@time.Rational::from_int(2)),
    Some(@time.Rational(1L, 2L)),
  ])
  let before = source.lower()
  @debug.assert_eq(
    snapshot.pat().entries()[0].entry_key(),
    before.pat().entries()[0].entry_key(),
  )
  @debug.assert_eq(
    snapshot.pat().entries()[1].entry_key(),
    before.pat().entries()[1].entry_key(),
  )
  assert_true(
    snapshot.pat().entries()[0].entry_key() !=
    snapshot.pat().entries()[1].entry_key(),
  )
  let raw = @pattern.stack([bass, lead]).entries()
  for i in 0..<entries.length() {
    @debug.assert_eq(
      snapshot.entry(i).unwrap().query(arc).map(e => e.event().value.get(Note)),
      raw[i].query(arc).map(e => e.value.get(Note)),
    )
  }
}

///|
test "document every preserves negative cycle selection and branch voice scopes" {
  let source = @pattern.PatternDoc::stack(id=pid("parts"), docs=[
    @pattern.PatternDoc::pure(id=pid("left"), value=n(1)),
    @pattern.PatternDoc::pure(id=pid("right"), value=n(2)),
  ])
  let snapshot = source
    .every(
      id=pid("every"),
      n=cycle_count(2),
      transformed=source.fast(id=pid("every-fast"), factor=times(2)),
    )
    .lower()
  let events = snapshot.query(doc_span(-1, 1, 1, 1))
  @debug.assert_eq(events.map(e => e.event().value), [
    n(1),
    n(2),
    n(1),
    n(1),
    n(2),
    n(2),
  ])
  assert_pattern_event_path(events[0], ["every", "parts", "left"])
  assert_pattern_event_path(events[1], ["every", "parts", "right"])
  for i in 2..<events.length() {
    assert_pattern_event_path(events[i], [
      "every", "parts", "left", "right", "every-fast",
    ])
  }
  @debug.assert_eq(snapshot.pat().entries().length(), 1)
  assert_false(snapshot.pat().same_content(snapshot.pat()))
}

///|
test "document jux preserves atomic material pan precedence and its content" {
  @cqc.check(
    (c : JuxPanCase) => {
      let n1 = c.n1.0
      let n2 = c.n2.0
      let atom_pan = c.atom_pan.0
      let source = @pattern.PatternDoc::stack(id=pid("parts"), docs=[
        @pattern.PatternDoc::atom(
          id=pid("left"),
          value=@pattern.ControlMap::single(Note, n1).set(Pan, atom_pan),
          content="note:\{n1} pan:\{atom_pan}",
        ),
        @pattern.PatternDoc::control_atom(id=pid("right"), key=Note, value=n2),
      ])
      let snapshot = source
        .jux(id=pid("jux"), transformed=source.rev(id=pid("jux-rev")))
        .lower()
      let events = snapshot.query(doc_span(0, 1, 1, 1))
      @debug.assert_eq(
        events.map(e => (e.event().value.get(Note), e.event().value.get(Pan))),
        [
          (Some(n1), Some(-1.0)),
          (Some(n2), Some(-1.0)),
          (Some(n1), Some(1.0)),
          (Some(n2), Some(1.0)),
        ],
      )
      for event in events {
        assert_pattern_event_path(event, [
          "jux", "parts", "left", "right", "jux-rev",
        ])
      }
      @debug.assert_eq(snapshot.pat().entries().length(), 1)
      let same_jux = source
        .jux(id=pid("jux"), transformed=source.rev(id=pid("jux-rev")))
        .lower()
        .pat()
      let diff_jux = source
        .jux(
          id=pid("jux"),
          transformed=source.fast(id=pid("jux-fast"), factor=times(2)),
        )
        .lower()
        .pat()
      assert_true(snapshot.pat().same_content(same_jux))
      assert_false(snapshot.pat().same_content(diff_jux))
      true
    },
    count=30,
  )
}

///|
#derive(Debug)
priv struct JuxNoteVal(Double)

///|
impl @cqc.Arbitrary for JuxNoteVal with fn arbitrary(size, rs) {
  @cqc.int_range(48, 71, inclusive=true)
  .map(n => JuxNoteVal(n.to_double()))
  .run(size, rs)
}

///|
impl @cqc.Shrink for JuxNoteVal with fn shrink(self) {
  @cqc.Shrink::shrink(self.0.to_int() - 48).map(d => {
    JuxNoteVal((48 + d).to_double())
  })
}

///|
#derive(Debug)
priv struct AtomPanVal(Double)

///|
impl @cqc.Arbitrary for AtomPanVal with fn arbitrary(size, rs) {
  @cqc.int_range(-9, 9, inclusive=true)
  .map(p => AtomPanVal(p.to_double() / 10.0))
  .run(size, rs)
}

///|
impl @cqc.Shrink for AtomPanVal with fn shrink(self) {
  @cqc.Shrink::shrink((self.0 * 10.0).round().to_int()).map(d => {
    AtomPanVal(d.to_double() / 10.0)
  })
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct JuxPanCase {
  n1 : JuxNoteVal
  n2 : JuxNoteVal
  atom_pan : AtomPanVal
}
