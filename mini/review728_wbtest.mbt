///|
/// Old members start at 10, 20, 30 etc. 99 means restarted at edit time.
fn review728_ticks(
  before : String,
  after : String,
  layer : Int32,
) -> Unit raise {
  let a = finish_score(PlaybackInput::text(before))
  let b = finish_score(PlaybackInput::text(after))
  let result = @build.compare_scores(a.program, b.program)
  let active = FixedArray::makei(SLOT_MEMBER_LIMIT, i => {
    (i.to_int64() + 1L) * 10L
  })
  let rows = FixedArray::make(SLOT_MEMBER_LIMIT, -1L)
  let count = @build.inherit_ticks(
    @build.loop_predecessors(result).unwrap(),
    active,
    rows,
    99L,
  )
  assert_true(count > layer)
  let previous = if layer == 3 { 3 } else { 1 }
  assert_eq(rows[layer], active[previous])
}

///|
test "728 ticks edit a different note layer" {
  review728_ticks(
    "stack(note(\"C4\"),note(\"60\").fadeIn(4))", "stack(note(\"D4\"),note(\"60\").fadeIn(4))",
    1,
  )
}

///|
test "728 parity edit a different note layer" {
  check_match(
    "stack(note(\"C4\"),note(\"60\").fadeIn(4))", "stack(note(\"D4\"),note(\"60\").fadeIn(4))",
    true,
  )
}

///|
test "728 ticks edit pitch outside a melody" {
  review728_ticks(
    "stack(note(\"C4\"),note(\"60 64 67\").fadeIn(4))", "stack(note(\"D4\"),note(\"60 64 67\").fadeIn(4))",
    1,
  )
}

///|
test "728 parity edit pitch outside a melody" {
  check_match(
    "stack(note(\"C4\"),note(\"60 64 67\").fadeIn(4))", "stack(note(\"D4\"),note(\"60 64 67\").fadeIn(4))",
    true,
  )
}

///|
test "728 ticks edit independent drum gain" {
  review728_ticks(
    "stack(s(\"bd\").gain(\"0.5 0.9\"),s(\"sd\").gain(\"0.50 1\").fadeIn(4))", "stack(s(\"bd\").gain(\"0.6 0.9\"),s(\"sd\").gain(\"0.50 1\").fadeIn(4))",
    1,
  )
}

///|
test "728 parity edit independent drum gain" {
  check_match(
    "stack(s(\"bd\").gain(\"0.5 0.9\"),s(\"sd\").gain(\"0.50 1\").fadeIn(4))", "stack(s(\"bd\").gain(\"0.6 0.9\"),s(\"sd\").gain(\"0.50 1\").fadeIn(4))",
    true,
  )
}

///|
test "728 ticks remove a separately voiced note" {
  review728_ticks(
    "stack(note(\"C4\").s(\"pad\"),note(\"60\").s(\"ping\").fadeIn(4))", "note(\"60\").s(\"ping\").fadeIn(4)",
    0,
  )
}

///|
test "728 parity remove a separately voiced note" {
  check_match(
    "stack(note(\"C4\").s(\"pad\"),note(\"60\").s(\"ping\").fadeIn(4))", "note(\"60\").s(\"ping\").fadeIn(4)",
    true,
  )
}

///|
test "728 ticks reorder different notes with a shared pitch" {
  review728_ticks(
    "stack(note(\"C4 E4\"), note(\"60 G4\").fadeIn(4))", "stack(note(\"60 G4\").fadeIn(4),note(\"C4 E4\"))",
    0,
  )
}

///|
test "728 parity reorder different notes with a shared pitch" {
  check_match(
    "stack(note(\"C4 E4\"), note(\"60 G4\").fadeIn(4))", "stack(note(\"60 G4\").fadeIn(4),note(\"C4 E4\"))",
    true,
  )
}

///|
test "728 ticks edit a different chord layer" {
  review728_ticks(
    "stack(chord(\"{C4,E4,G4}\"),chord(\"{60,64,67}\").fadeIn(4))", "stack(chord(\"D\"),chord(\"{60,64,67}\").fadeIn(4))",
    3,
  )
}

///|
test "728 parity edit a different chord layer" {
  check_match(
    "stack(chord(\"{C4,E4,G4}\"),chord(\"{60,64,67}\").fadeIn(4))", "stack(chord(\"D\"),chord(\"{60,64,67}\").fadeIn(4))",
    true,
  )
}

///|
test "728 ticks normalize a note spelling" {
  review728_ticks(
    "stack(note(\"C4\"),note(\"60\").fadeIn(4))", "stack(note(\"60\"),note(\"60\").fadeIn(4))",
    1,
  )
}

///|
test "728 parity normalize a note spelling" {
  check_match(
    "stack(note(\"C4\"),note(\"60\").fadeIn(4))", "stack(note(\"60\"),note(\"60\").fadeIn(4))",
    true,
  )
}

///|
test "728 ticks remove sibling with simple rest" {
  review728_ticks(
    "stack(s(\"bd ~\"),s(\"sd ~\").fadeIn(4))", "s(\"sd ~\").fadeIn(4)", 0,
  )
}

///|
test "728 parity remove sibling with simple rest" {
  check_match(
    "stack(s(\"bd ~\"),s(\"sd ~\").fadeIn(4))", "s(\"sd ~\").fadeIn(4)", true,
  )
}

///|
test "728 ticks remove sibling with repeated rest" {
  review728_ticks(
    "stack(s(\"~*2 bd\"),s(\"~*2 sd\").fadeIn(4))", "s(\"~*2 sd\").fadeIn(4)", 0,
  )
}

///|
test "728 parity remove sibling with repeated rest" {
  check_match(
    "stack(s(\"~*2 bd\"),s(\"~*2 sd\").fadeIn(4))", "s(\"~*2 sd\").fadeIn(4)", true,
  )
}

///|
test "728 ticks remove sibling with rest group" {
  review728_ticks(
    "stack(s(\"[~ ~] bd\"),s(\"[~ ~] sd\").fadeIn(4))", "s(\"[~ ~] sd\").fadeIn(4)",
    0,
  )
}

///|
test "728 parity remove sibling with rest group" {
  check_match(
    "stack(s(\"[~ ~] bd\"),s(\"[~ ~] sd\").fadeIn(4))", "s(\"[~ ~] sd\").fadeIn(4)",
    true,
  )
}

///|
test "728 ticks remove sibling with a slow rest" {
  review728_ticks(
    "stack(s(\"~/2 bd\"),s(\"~/2 sd\").fadeIn(4))", "s(\"~/2 sd\").fadeIn(4)", 0,
  )
}

///|
test "728 parity remove sibling with a slow rest" {
  check_match(
    "stack(s(\"~/2 bd\"),s(\"~/2 sd\").fadeIn(4))", "s(\"~/2 sd\").fadeIn(4)", true,
  )
}

///|
test "728 ticks remove sibling with zero pulses" {
  review728_ticks(
    "stack(s(\"hh(0,4)*2 bd\"),s(\"hh(0,4)*2 sd\").fadeIn(4))", "s(\"hh(0,4)*2 sd\").fadeIn(4)",
    0,
  )
}

///|
test "728 parity remove sibling with zero pulses" {
  check_match(
    "stack(s(\"hh(0,4)*2 bd\"),s(\"hh(0,4)*2 sd\").fadeIn(4))", "s(\"hh(0,4)*2 sd\").fadeIn(4)",
    true,
  )
}

///|
test "728 ticks edit independent note using named layer" {
  review728_ticks(
    "let x=note(\"60\").fadeIn(4);stack(note(\"C4\"),x)", "let x=note(\"60\").fadeIn(4);stack(note(\"D4\"),x)",
    1,
  )
}

///|
test "728 parity edit independent note using named layer" {
  check_match(
    "let x=note(\"60\").fadeIn(4);stack(note(\"C4\"),x)", "let x=note(\"60\").fadeIn(4);stack(note(\"D4\"),x)",
    true,
  )
}
