///|
test "stack associativity preserves ordered events" {
  let a = @pattern.Pat::pure(@pattern.ControlMap::single(Note, 48.0))
  let b = @pattern.Pat::pure(@pattern.ControlMap::single(Note, 60.0))
  let c = @pattern.Pat::pure(@pattern.ControlMap::single(Note, 72.0))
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
  }
}

///|
test "stack removes silence, owns inputs, and preserves duplicates" {
  let a = @pattern.Pat::pure(@pattern.ControlMap::single(Note, 60.0)).slow(
    times(3),
  )
  let silent = @pattern.Pat::silence()
  let arc = span(0, 1, 1, 1)
  assert_eq(
    @pattern.stack([silent, a, silent]).query(arc).map(e => e.value.get(Note)),
    [Some(60.0)],
  )
  let empty : @pattern.Pat[@pattern.ControlMap] = @pattern.stack([])
  assert_true(empty.query(arc).is_empty())
  let inputs = [a, silent, a]
  let combined = @pattern.stack(inputs)
  inputs[0] = @pattern.Pat::pure(@pattern.ControlMap::single(Note, 72.0))
  assert_eq(combined.query(arc).map(e => e.value.get(Note)), [
    Some(60.0),
    Some(60.0),
  ])
}

///|
test "stacking a reversed overlay preserves its query order" {
  let a = @pattern.Pat::pure(@pattern.ControlMap::single(Note, 60.0))
  let b = @pattern.Pat::pure(@pattern.ControlMap::single(Note, 72.0))
  let c = @pattern.Pat::pure(@pattern.ControlMap::single(Note, 84.0))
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
