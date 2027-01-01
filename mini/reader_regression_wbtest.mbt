///|
/// `source` plays, so reading it must not report an error.
fn assert_playable_source_reads(source : String) -> Unit raise {
  guard Draft(source).playback_input() is Ok(input) else {
    fail("expected a playable source")
  }
  let cycle = @time.Span(@time.Rational::zero(), @time.Rational::one())
  ignore(input.reader().events(during=cycle))
}

///|
test "R1 nine nested let bindings can be read" {
  let mut source = "let a0 = s(\"bd hh\");"
  for i in 1..<9 {
    source = source + "let a\{i} = a\{i - 1}.gain(0.9);"
  }
  assert_playable_source_reads(source + "a8")
}

///|
test "R2 a 256-step sequence can be read" {
  let steps = Array::make(256, "C4").join(" ")
  assert_playable_source_reads("note(\"\{steps}\").slow(8)")
}

///|
test "R3 ply repeats a slice of the sound chosen at the slice's onset" {
  ignore(check_program("s(\"bd sd\").slice(2, \"0\").ply(2)"))
}

///|
test "R4 a change of the third chord note changes only that member's content" {
  let a = rank_score("chord(\"{60,64,67}\")")
  let b = rank_score("chord(\"{60,64,68}\")")
  joint_ranks(a, b)
  let same = Array::makei(3, i => a.loop_rank(i) == b.loop_rank(i))
  assert_eq(same, [true, true, false])
}

///|
test "R1b scramble(256), 17 nested degradeBy, and 17 nested .s() can be read" {
  assert_playable_source_reads("note(\"60 62\").scramble(256)")
  let mut degraded = "s(\"bd\")"
  for _ in 0..<17 {
    degraded = degraded + ".degradeBy(0.5)"
  }
  assert_playable_source_reads(degraded)
  let mut voiced = "note(\"60\")"
  for _ in 0..<17 {
    voiced = voiced + ".s(\"bass pad\")"
  }
  assert_playable_source_reads(voiced)
}

///|
test "R3b nested slice inside jux(rev()) matches ScoreQuery" {
  ignore(
    check_program(
      "s(\"bd sd hh cp\").jux(fast(2)).slice(4, \"0 1\").jux(rev()).slice(2, \"0 1\")",
    ),
  )
}

///|
test "Draft::locate_origin returns Untracked for events without source atom" {
  let draft = Draft("note(\"60\")")
  let untracked = @score.ScoreReader::of_expr(
    match
      parse_source("note(\"60\")", catalog=@palette.Catalog::standard()).body() {
      Pattern(e) => e
      _ => fail("expected pattern")
    },
  )
  let events = untracked.events(
    during=@time.Span(@time.Rational::from_int(0), @time.Rational::from_int(1)),
  )
  assert_eq(draft.locate_origin(events[0]), Unavailable(Untracked))
}
