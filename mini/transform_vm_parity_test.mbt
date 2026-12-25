///|
/// Rows of one query as text, so a failure shows both sides. Controls are
/// sorted by name, since the two evaluators insert them in different orders.
fn vm_parity_row(
  whole : @time.Span,
  part : @time.Span,
  value : @score.ScoreEvent,
) -> String {
  let controls = value.controls
    .entries()
    .iter()
    .map(entry => {
      let rounded = (entry.1 * 1.0e9).round() / 1.0e9
      "\{entry.0.name()}=\{rounded}"
    })
    .collect()
  controls.sort()
  "\{whole} \{part} \{value.note.sound.name()}@\{value.note.pitch} \{controls.join(",")}"
}

///|
/// `TransformVM` and `PatternExpr::to_snapshot` agree on `source` in `span`.
fn assert_vm_matches(source : String, span : @time.Span) -> Unit raise {
  let expr = @mini.parse(source).expr()
  let expected = expr
    .to_snapshot()
    .query(span)
    .map(item => {
      let event = item.event()
      vm_parity_row(event.whole.unwrap(), event.part, event.value)
    })
  let program = @score.VmProgram::compile(expr)
  let actual = @score.TransformVM()
    .query_events(program, span)
    .map(event => vm_parity_row(event.whole, event.part, event.value))
  assert_eq(actual, expected)
}

///|
let vm_two_cycles : @time.Span = @time.Span::cycles(0, 2)

///|
test "R1 an outer control pattern overrides an inner static value" {
  assert_vm_matches(
    "note(\"C4 E4 G4 A4\").lpf(1000).lpf(\"200 400\")", vm_two_cycles,
  )
}

///|
test "R1 an outer pan pattern overrides jux" {
  assert_vm_matches("note(\"C4 E4\").jux(rev()).pan(\"-1 1\")", vm_two_cycles)
}

///|
test "R2 degradeBy draws the same hits after s()" {
  assert_vm_matches("note(\"C4*8\").s(\"bass\").degradeBy(0.5)", vm_two_cycles)
}

///|
test "R2 degradeBy draws the same hits after a control pattern" {
  assert_vm_matches(
    "note(\"C4*8\").gain(\"0.3 0.8\").degradeBy(0.5)", vm_two_cycles,
  )
}

///|
test "R2 degradeBy draws the same hits after a signal with a rate" {
  assert_vm_matches(
    "note(\"C4*8\").pan(sine.slow(2)).degradeBy(0.5)", vm_two_cycles,
  )
}

///|
test "R3 ply repeats an event that degradeBy already kept or dropped" {
  assert_vm_matches("s(\"hh*4\").degradeBy(0.5).ply(2)", vm_two_cycles)
}

///|
test "R3 ply repeats the sound chosen at the note's onset" {
  assert_vm_matches("note(\"C4\").s(\"bass pad\").ply(2)", vm_two_cycles)
}

///|
test "R4 a signal inside a slice body follows outer time transforms" {
  assert_vm_matches(
    "s(\"ping\").pan(saw).slice(4, \"0 1 2 3\").fast(2)", vm_two_cycles,
  )
}

///|
test "R5 a control pattern is read at the slice's onset" {
  assert_vm_matches(
    "s(\"ping\").lpf(\"200 400\").slice(4, \"0 1 2 3\")", vm_two_cycles,
  )
}

///|
test "R5 a later query of a sounding note reads the current step" {
  assert_vm_matches(
    "note(\"C4\").gain(\"0.3 0.8\")",
    @time.Span(@time.Rational(5L, 8L), @time.Rational(3L, 4L)),
  )
}

///|
test "R6 fadeIn multiplies an outer gain signal" {
  assert_vm_matches("note(\"C4 E4 G4 A4\").fadeIn(4).gain(sine)", vm_two_cycles)
}

///|
test "R7 the last of simultaneous control values wins" {
  assert_vm_matches("note(\"C4 E4\").gain(\"0.5, 0.25\")", vm_two_cycles)
}

///|
test "R8 a ten-note chord keeps every note through slice" {
  assert_vm_matches(
    "chord(\"{48,50,52,53,55,57,59,60,62,64}\").s(\"ping\").slice(4, \"0 1 2 3\")",
    vm_two_cycles,
  )
}

///|
test "R9 nested slices keep simultaneous inner indices" {
  assert_vm_matches(
    "s(\"ping\").slice(4, \"0, 1\").slice(2, \"0 1\")", vm_two_cycles,
  )
}

///|
test "R10 a sequence of 128 steps compiles" {
  let steps = Array::make(128, "C4").join(" ")
  assert_vm_matches("note(\"\{steps}\").slow(8)", vm_two_cycles)
}

///|
test "control: patterns that already agree" {
  assert_vm_matches("s(\"bd hh sd hh\").every(4, rev())", vm_two_cycles)
  assert_vm_matches("s(\"hh*8\").ply(2).degradeBy(0.5)", vm_two_cycles)
  assert_vm_matches("note(\"C4 E4\").pan(sine).fast(3)", vm_two_cycles)
}

///|
test "R_iter_saw: slow(2).pan(saw).iter(4)" {
  assert_vm_matches("note(\"C4\").slow(2).pan(saw).iter(4)", vm_two_cycles)
}
