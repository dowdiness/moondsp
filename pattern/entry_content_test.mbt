///|
test "editing event controls leaves source content unchanged" {
  let source = @pattern.control(Note, 60.0)
  let arc = span(0, 1, 1, 1)
  let value = source.query(arc)[0].value
  let with_lpf = value.set(LowpassCutoff, 800.0)
  let replaced = with_lpf.merge(@pattern.ControlMap::single(Note, 72.0))
  let exported = replaced.entries()
  exported[Note] = 12.0
  assert_eq(with_lpf.entries(), Map([(Note, 60.0), (LowpassCutoff, 800.0)]))
  assert_eq(replaced.entries(), Map([(Note, 72.0), (LowpassCutoff, 800.0)]))
  assert_eq(source.query(arc)[0].value.entries(), Map([(Note, 60.0)]))
  assert_true(source.same_content(@pattern.control(Note, 60.0)))
}

///|
test "content comparison distinguishes values but ignores material grouping" {
  let a = @pattern.stack([@pattern.control(Note, 60.0).material()]).material()
  let b = @pattern.stack([@pattern.control(Note, 60.0)]).material()
  let changed = @pattern.stack([@pattern.control(Note, 61.0).material()]).material()
  assert_true(a.same_content(b))
  assert_false(a.same_content(changed))
}

///|
test "sequence owns its inputs so content and events stay consistent" {
  let inputs = [@pattern.control(Note, 60.0)]
  let sequence = @pattern.sequence(inputs)
  inputs[0] = @pattern.control(Note, 72.0)
  assert_eq(sequence.query(span(0, 1, 1, 1))[0].value.get(Note), Some(60.0))
  assert_true(
    sequence.same_content(@pattern.sequence([@pattern.control(Note, 60.0)])),
  )
}

///|
test "control selection tracks both predicate and selected events" {
  let source = @pattern.stack([
    @pattern.control(Note, 60.0),
    @pattern.control(Gain, 0.5),
  ])
  let notes = source.select_control(Note)
  let missing = source.select_control(Note, value=38.0)
  assert_eq(notes.query(span(0, 1, 1, 1)).map(e => e.value.entries()), [
    Map([(Note, 60.0)]),
  ])
  assert_eq(missing.query(span(0, 1, 1, 1)).length(), 0)
  assert_true(notes.same_content(source.select_control(Note)))
  assert_false(missing.same_content(source.select_control(Note, value=60.0)))
}

///|
test "known time operations track their operation and parameters" {
  let base_doc = @pattern.PatternDoc::atom(
    id=pid("ec-base"),
    value=@pattern.ControlMap::empty().set(Note, 60.0),
    content="note:60",
  )
  let rev_doc = base_doc.rev(id=pid("ec-rev"))
  let fast_doc = base_doc.fast(id=pid("ec-fast"), factor=times(2))
  let e2a = base_doc
    .every(id=pid("ec-e2a"), n=cycle_count(2), transformed=rev_doc)
    .lower()
    .pat()
  let e2b = base_doc
    .every(id=pid("ec-e2b"), n=cycle_count(2), transformed=rev_doc)
    .lower()
    .pat()
  let e3 = base_doc
    .every(id=pid("ec-e3"), n=cycle_count(3), transformed=rev_doc)
    .lower()
    .pat()
  assert_true(e2a.same_content(e2b))
  assert_false(e2a.same_content(e3))
  let j_rev_a = base_doc
    .jux(id=pid("ec-jra"), transformed=rev_doc)
    .lower()
    .pat()
  let j_rev_b = base_doc
    .jux(id=pid("ec-jrb"), transformed=rev_doc)
    .lower()
    .pat()
  let j_fast = base_doc.jux(id=pid("ec-jf"), transformed=fast_doc).lower().pat()
  assert_true(j_rev_a.same_content(j_rev_b))
  assert_false(j_rev_a.same_content(j_fast))
}

///|
test "grouping and known transforms cannot identify arbitrary code" {
  let source = @pattern.control(Note, 60.0)
  let unknown = @pattern.Pat::from_query(arc => source.query(arc))
  assert_false(unknown.same_content(unknown))
  let grouped = unknown.material().slow(times(3))
  assert_false(grouped.same_content(grouped))
  let filtered = @pattern.control(Note, 60.0)
    .filter_map(v => Some(v))
    .material()
  assert_false(filtered.same_content(filtered))
  let combined = @pattern.stack([@pattern.control(Note, 60.0), unknown]).material()
  assert_false(combined.same_content(combined))
}

///|
test "overlay content ignores material boundaries" {
  let a = @pattern.control(Note, 60.0)
  let b = @pattern.control(Note, 64.0)
  let c = @pattern.control(Note, 67.0)
  let plain = (a + b + c).material()
  let arc = span(0, 1, 2, 1)
  for subgroup in [a + b, (a + b).material()] {
    let annotated = (subgroup + c).material()
    assert_eq(
      annotated.query(arc).map(e => (e.whole, e.part, e.value.entries())),
      plain.query(arc).map(e => (e.whole, e.part, e.value.entries())),
    )
    assert_true(annotated.same_content(plain))
    assert_true(annotated.rev().same_content(plain.rev()))
  }
}

///|
test "silent playback placeholders do not change overlay content" {
  let a = @pattern.control(Note, 60.0)
  let silent = @pattern.Pat::silence().material()
  let annotated = a + silent
  assert_eq(annotated.entries().length(), 2)
  assert_true(annotated.material().same_content(a.material()))
  assert_true(
    (silent + silent)
    .material()
    .same_content(@pattern.Pat::silence().material()),
  )
}

///|
test "content normalization preserves opaque queries order and unknown callbacks" {
  let a = @pattern.control(Note, 60.0)
  let b = @pattern.control(Note, 64.0)
  let c = @pattern.control(Note, 67.0)
  let wrapped = (a + b).rev().material()
  assert_false(
    (wrapped + c).material().same_content((a.rev() + b.rev() + c).material()),
  )
  assert_false((a + b).material().same_content((b + a).material()))
  assert_false((a + a).material().same_content(a.material()))
  let unknown = (a + b).filter_map(v => Some(v)).material()
  let combined = (unknown + c).material()
  assert_false(combined.same_content(combined))
}
