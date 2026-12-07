///|
test "Draft and Playable report parsed let declarations with body ranges and references" {
  let source =
    #|// let decoy = s("bd");
    #|let kick = /* comment */ (s("bd ~")) /* trailing */;
    #|bpm(120);
    #|let hats = s("hh*4").gain(0.4);
    #|let beat = stack(kick, hats, kick.fast(2));
    #|let keys = note("C4 E4").s("piano_c4");
    #|song(
    #|  section("a", 1, stack(beat, keys)),
    #|  part("p1", "a")
    #|)
  let draft = @mini.Draft(source)
  let from_draft = draft.declarations()
  let window = @pattern.QueryWindow::from_span(@pattern.Rational::from_int(1)).unwrap()
  let playable = match draft.check_playback_within(window) {
    Ok(playable) => playable
    Err(diag) => fail("unexpected diagnostic: \{diag.problem().message()}")
  }
  let from_playable = playable.declarations()
  @debug.assert_eq(from_draft, from_playable)
  @debug.assert_eq(from_draft.map(d => d.name), ["kick", "hats", "beat", "keys"])
  @debug.assert_eq(
    from_draft.map(d => source[d.body.start():d.body.end()].to_owned()),
    [
      "(s(\"bd ~\"))", "s(\"hh*4\").gain(0.4)", "stack(kick, hats, kick.fast(2))",
      "note(\"C4 E4\").s(\"piano_c4\")",
    ],
  )
  @debug.assert_eq(from_draft.map(d => d.references), [
    [],
    [],
    ["kick", "hats"],
    [],
  ])
}

///|
test "Draft::declarations returns empty on unparsable source and isolates returned arrays" {
  let bad = @mini.Draft("let x = s(\"bd\"")
  @debug.assert_eq(bad.declarations(), [])

  let source = "let a = s(\"bd\");\nlet b = stack(a, s(\"sd\"));\nb"
  let draft = @mini.Draft(source)
  let first = draft.declarations()
  first[1].references.push("mutated")
  first.clear()
  let second = draft.declarations()
  @debug.assert_eq(second.map(d => (d.name, d.references)), [
    ("a", []),
    ("b", ["a"]),
  ])
}

///|
test "Draft::declarations works with dollar stack programs and notes with .s" {
  let source =
    #|let bass = note("c3 e3");
    #|let lead = bass.s("piano_c4");
    #|$: lead
    #|$: s("hh*4")
  let draft = @mini.Draft(source)
  let decls = draft.declarations()
  @debug.assert_eq(decls.map(d => (d.name, d.references)), [
    ("bass", []),
    ("lead", ["bass"]),
  ])
  @debug.assert_eq(
    decls.map(d => source[d.body.start():d.body.end()].to_owned()),
    ["note(\"c3 e3\")", "bass.s(\"piano_c4\")"],
  )
}
