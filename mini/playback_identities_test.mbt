///|
fn wire_test_input(text : String) -> @mini.PlaybackInput raise {
  let draft = @mini.Draft(text)
  match draft.prepare_playback() {
    Ok(input) => input
    Err(diagnostic) => fail(diagnostic.problem.to_string())
  }
}

///|
fn wire_test_program(input : @mini.PlaybackInput) -> @score.ScoreProgram raise {
  input.compile_program()
}

///|
/// The origins of the notes in the first cycle.
fn origins_of(input : @mini.PlaybackInput) -> Array[TestOrigin] raise {
  query_program(wire_test_program(input), cycle_span(0, 1)).map(
    TestOrigin::from_event,
  )
}

///|
test "a text with its identities is the same input elsewhere, and a draft finds what plays" {
  for
    text in [
      "let tone = note(\"60\"); stack(tone, tone)", "let unused = note(\"62\"); let tone = note(\"60 [64 67]\"); tone.gain(sine)",
      "let fx = s(\"bd\"); song(section(\"a\",1,stack(fx, note(\"60\"))),part(\"a1\",\"a\"))",
    ] {
    let draft = @mini.Draft(text)
    guard draft.prepare_playback() is Ok(input) else { fail(text) }
    let before = origins_of(input)
    let edit = @mini.TextEdit(from=0, to=0, inserted=" ")
    let base = draft.state().version()
    ignore(draft.edit(@mini.EditTransaction(base~, edits=[edit])).unwrap())
    // The other instance can know more samples than the draft did.
    let more = @palette.Catalog::standard().add_sample(
      "rain",
      root=@pitch.RootPitch(69.0),
    )
    for catalog in [@palette.Catalog::standard(), more] {
      let there = @mini.PlaybackInput::identified(
        text,
        input.identities(),
        catalog~,
      )
      assert_eq(there.identities(), input.identities())
      let origins = origins_of(there)
      assert_eq(origins, before)
      assert_true(
        origins.iter().all(origin => origin.locate_in(draft) is Located(_, _)),
      )
    }
  }
}

///|
test "identities that are not those of the text are refused, never replaced" {
  let text = "let unused = note(\"62\"); let tone = note(\"60\"); tone"
  let identities = wire_test_input(text).identities()
  let is_refused = (text : String, identities : ArrayView[Int64]) => {
    try {
      ignore(@mini.PlaybackInput::identified(text, identities))
      false
    } catch {
      Internal(_) => true
      _ => false
    }
  }
  assert_false(is_refused(text, identities))
  for length in 0..<identities.length() {
    assert_true(is_refused(text, identities[:length]), msg="\{length}")
  }
  assert_true(is_refused(text, [..identities, 100L]))
  assert_true(is_refused(text + ".gain(sine)", identities))
  for wrong in [0L, -1L] {
    for at in 0..<identities.length() {
      let numbers = identities.copy()
      numbers[at] = wrong
      assert_true(is_refused(text, numbers), msg="\{wrong} at \{at}")
    }
  }
}

///|
test "a text without a draft has identities of its own" {
  let text = "note(\"60\")"
  let (a, b) = (
    @mini.PlaybackInput::text(text),
    @mini.PlaybackInput::text(text),
  )
  assert_true(a.identities()[0] != b.identities()[0])
  let there = @mini.PlaybackInput::identified(text, a.identities())
  assert_eq(origins_of(there), origins_of(a))
}

///|
test "identities keep the epoch of the source when it is not that of the document" {
  let text = "let tone = note(\"60\"); tone"
  let song = "song(section(\"a\",1,note(\"60\")),part(\"p\",\"a\"))"
  let draft = @mini.Draft(text)
  guard draft.prepare_playback() is Ok(initial) else { fail("expected input") }
  let old = origins_of(initial)[0]
  for inserted in [song, text] {
    let state = draft.state()
    let edit = @mini.TextEdit(from=0, to=state.text().length(), inserted~)
    let base = state.version()
    ignore(draft.edit(@mini.EditTransaction(base~, edits=[edit])).unwrap())
  }
  guard draft.prepare_playback() is Ok(input) else {
    fail("expected restored input")
  }
  let there = @mini.PlaybackInput::identified(text, input.identities())
  let origin = origins_of(there)[0]
  assert_eq(origin, origins_of(input)[0])
  assert_true(origin.atom().epoch != old.atom().epoch)
  assert_true(origin.locate_in(draft) is Located(_, _))
  assert_true(old.locate_in(draft) is Unavailable(SourceReset))
}
