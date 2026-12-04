///|
test "overlay associativity preserves ordered events content and entry addresses" {
  let a = @pattern.control(Note, 48.0)
  let b = @pattern.control(Note, 60.0)
  let c = @pattern.control(Note, 72.0)
  let flat = @pattern.stack([a, b, c])
  let arc = span(0, 1, 2, 1)
  assert_eq(flat.query(arc).map(e => e.value.get(Note)), [
    Some(48.0),
    Some(48.0),
    Some(60.0),
    Some(60.0),
    Some(72.0),
    Some(72.0),
  ])
  for
    grouped in [
      a + b + c,
      a + (b + c),
      @pattern.stack([@pattern.stack([a, b]), c]),
    ] {
    @debug.assert_eq(
      grouped.query(arc).map(e => (e.whole, e.part, e.value.entries())),
      flat.query(arc).map(e => (e.whole, e.part, e.value.entries())),
    )
    assert_true(grouped.material().same_content(flat.material()))
    assert_eq(
      grouped.entries().map(p => p.entry_key()),
      flat.entries().map(p => p.entry_key()),
    )
  }
}

///|
test "overlay removes anonymous silence but owns inputs and preserves duplicates" {
  let a = @pattern.control(Note, 60.0).slow(times(3))
  let silent = @pattern.Pat::silence()
  assert_true(@pattern.stack([silent, a, silent]).same_content(a))
  assert_true(@pattern.stack([a]).same_content(a))
  let empty : @pattern.Pat[@pattern.ControlMap] = @pattern.stack([])
  assert_true(empty.same_content(silent))
  let inputs = [a, silent, a]
  let combined = @pattern.stack(inputs)
  inputs[0] = @pattern.control(Note, 72.0)
  assert_eq(combined.query(span(0, 1, 1, 1)).map(e => e.value.get(Note)), [
    Some(60.0),
    Some(60.0),
  ])
  assert_true(combined.same_content(a + a))
}

///|
test "normalization does not rebuild reverse queries from entry projections" {
  let a = @pattern.control(Note, 60.0)
  let b = @pattern.control(Note, 72.0)
  let c = @pattern.control(Note, 84.0)
  let reversed = (a + b).rev()
  let arc = span(0, 1, 2, 1)
  let actual = @pattern.stack([reversed, c]).query(arc)
  @debug.assert_eq(
    actual.map(e => (e.whole, e.part, e.value.entries())),
    (reversed.query(arc) + c.query(arc)).map(e => {
      (e.whole, e.part, e.value.entries())
    }),
  )
  assert_eq(actual.map(e => e.value.get(Note)), [
    Some(60.0),
    Some(72.0),
    Some(60.0),
    Some(72.0),
    Some(84.0),
    Some(84.0),
  ])
}

///|
test "overlays keep independent clocks while material explicitly groups them" {
  let three = Some(@pattern.Rational::from_int(3))
  let four = Some(@pattern.Rational::from_int(4))
  let named = @pattern.control(Note, 60.0).slow(times(3)) +
    @pattern.control(Note, 72.0).slow(times(4))
  assert_eq(named.entries().map(p => p.entry_period().map(p => p.cycles())), [
    three, four,
  ])
  assert_eq(named.material().entries().length(), 1)
  // The group repeats once both layers do: lcm(3, 4) = 12 cycles, then
  // slow(2) makes it 24.
  let grouped = named.material().slow(times(2)).entries()[0]
  assert_eq(
    (grouped + @pattern.control(Note, 84.0).slow(times(3)))
    .entries()
    .map(p => p.entry_period().map(p => p.cycles())),
    [Some(@pattern.Rational::from_int(24)), three],
  )
  let rest : @pattern.Pat[Int32] = @pattern.Pat::silence()
    .slow(times(3))
    .material()
  assert_eq(rest.entries().map(p => p.entry_period().map(p => p.cycles())), [
    three,
  ])
  assert_true(rest.query(span(0, 1, 4, 1)).is_empty())
}
