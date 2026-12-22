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

///|
fn review728_ticks_from(
  before : String,
  after : String,
  old_layer : Int32,
  new_layer : Int32,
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
  assert_true(count > new_layer)
  assert_eq(rows[new_layer], active[old_layer])
}

///|
test "728 recheck P1 duplicate pure-silence structures compile and match" {
  for
    source in [
      "stack(s(\"~ ~\"), s(\"[~ ~] bd\"))", "stack(s(\"~ ~\"), s(\"~ ~\"))", "stack(s(\"~*2\"), s(\"~*2 sd\"))",
      "stack(s(\"~ ~\"), s(\"~ ~\"), s(\"bd\"))", "s(\"[~ ~] [~ ~] bd\")", "s(\"~*2 ~*2 bd\")",
    ] {
    let input = match Draft(source).prepare_playback() {
      Ok(input) => input
      Err(diag) => fail("unexpected error for \{source}: \{diag.problem()}")
    }
    ignore(input.lower())
    check_key_edit(source, source)
    check_match(source, source, true)
  }
  for
    (before, after) in [
      (
        "stack(s(\"~ ~\"), s(\"[~ ~] bd\").fadeIn(4))", "s(\"[~ ~] bd\").fadeIn(4)",
      ),
      ("stack(s(\"~*2\"), s(\"~*2 sd\").fadeIn(4))", "s(\"~*2 sd\").fadeIn(4)"),
      ("stack(s(\"~? bd\"), s(\"~? sd\").fadeIn(4))", "s(\"~? sd\").fadeIn(4)"),
      ("s(\"[~ ~] [~ ~] bd\")", "stack(s(\"~ ~\"), s(\"[~ ~] [~ ~] bd\"))"),
    ] {
    check_key_edit(before, after)
    check_match(before, after, true)
  }
  review728_ticks_from(
    "stack(s(\"~ ~\"), s(\"[~ ~] bd\").fadeIn(4))", "s(\"[~ ~] bd\").fadeIn(4)",
    1, 0,
  )
  check_key_edit("stack(s(\"~ ~\"), s(\"~ ~\"))", "s(\"~ ~\")")
  check_match("stack(s(\"~ ~\"), s(\"~ ~\"))", "s(\"~ ~\")", true)
  review728_ticks_from(
    "stack(s(\"~*2\"), s(\"~*2 sd\").fadeIn(4))", "s(\"~*2 sd\").fadeIn(4)", 0, 0,
  )
  review728_ticks(
    "stack(s(\"~? bd\"), s(\"~? sd\").fadeIn(4))", "s(\"~? sd\").fadeIn(4)", 0,
  )
}

///|
test "728 recheck P2 comma-separated overlay preserves sibling fadeIn" {
  for
    (before, after) in [
      ("note(\"60,64\").fadeIn(4)", "note(\"62,64\").fadeIn(4)"),
      ("s(\"bd,sd\").fadeIn(4)", "s(\"hh,sd\").fadeIn(4)"),
      (
        "stack(s(\"bd\"), s(\"sd\")).fadeIn(4)", "stack(s(\"hh\"), s(\"sd\")).fadeIn(4)",
      ),
    ] {
    review728_ticks(before, after, 1)
    check_key_edit(before, after)
    check_match(before, after, true)
  }
}

///|
test "728 recheck P2 distinct control values and duration weights isolate layers" {
  for
    (before, after) in [
      (
        "stack(note(\"C4\").fadeIn(2), note(\"60\").fadeIn(4))", "stack(note(\"D4\").fadeIn(2), note(\"60\").fadeIn(4))",
      ),
      (
        "stack(note(\"C4\").pan(-1), note(\"60\").pan(1).fadeIn(4))", "stack(note(\"D4\").pan(-1), note(\"60\").pan(1).fadeIn(4))",
      ),
      (
        "stack(note(\"C4\").gain(0.5), note(\"60\").fadeIn(4))", "stack(note(\"D4\").gain(0.5), note(\"60\").fadeIn(4))",
      ),
      (
        "stack(note(\"C4@2 E4\"), note(\"60@3 64\").fadeIn(4))", "stack(note(\"D4@2 E4\"), note(\"60@3 64\").fadeIn(4))",
      ),
    ] {
    review728_ticks(before, after, 1)
    check_key_edit(before, after)
    check_match(before, after, true)
  }
}

///|
test "728 recheck P2 identity iter(1) and ply(1) preserve fadeIn" {
  for
    (before, after) in [
      ("s(\"bd\").fadeIn(4)", "s(\"bd\").iter(1).fadeIn(4)"),
      ("s(\"bd\").fadeIn(4)", "s(\"bd\").ply(1).fadeIn(4)"),
    ] {
    review728_ticks_from(before, after, 0, 0)
    check_key_edit(before, after)
    check_match(before, after, true)
  }
}

///|
test "730 review P2: MergeValues preserves duplicate layer occurrence keys" {
  for
    code in [
      "note(\"60,60\").s(\"pad\")", "note(\"60,60\").s(\"pad bass\")", "note(\"60,60,60\").s(\"pad\")",
      "chord(\"C,C\").s(\"pad\")", "note(\"60,60\").s(\"pad\").s(\"bass\")",
    ] {
    guard PlaybackInput::text(code).lower() is Pattern(snapshot) else {
      fail("expected pattern for \{code}")
    }
    let keys = snapshot.pat().entries().map(e => e.entry_key())
    for i in 0..<keys.length() {
      review728_ticks_from(code, code, i, i)
    }
    let unique : Map[String, Unit] = Map([])
    for k in keys {
      unique[k] = ()
    }
    let joined = keys.join(", ")
    assert_eq(
      unique.length(),
      keys.length(),
      msg="duplicate keys in \{code}: \{joined}",
    )
  }
}

///|
test "730 review P2: structural_key distinguishes nested boundaries" {
  for
    (a, b) in [
      ("s(\"[bd sd] hh cp\")", "s(\"[bd sd hh] cp\")"),
      ("s(\"[~ ~] ~ ~\")", "s(\"[~ ~ ~] ~\")"),
      ("s(\"[bd sd] hh cp\").jux(rev())", "s(\"[bd sd hh] cp\").jux(rev())"),
      (
        "s(\"[bd sd] hh cp\").every(2, rev())", "s(\"[bd sd hh] cp\").every(2, rev())",
      ),
    ] {
    check_key_edit(a, b)
    guard PlaybackInput::text(a).lower() is Pattern(sa) else {
      fail("expected pattern")
    }
    guard PlaybackInput::text(b).lower() is Pattern(sb) else {
      fail("expected pattern")
    }
    assert_true(
      sa.pat().entries()[0].entry_key() != sb.pat().entries()[0].entry_key(),
      msg="keys collided for \{a} vs \{b}",
    )
  }
}
