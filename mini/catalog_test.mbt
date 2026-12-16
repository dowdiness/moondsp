///|
fn rain_catalog(root~ : Double = 53.0) -> @sound.Catalog raise {
  let name = @sound.SampleName::parse("rain_1").unwrap()
  match @sound.Catalog::standard().add(name~, root=@pitch.RootPitch(root)) {
    Ok(catalog) => catalog
    Err(message) => fail(message)
  }
}

///|
test "an explicit empty catalog never searches the factory bank" {
  let catalog = @sound.Catalog::empty()
  assert_true(@mini.vocabulary(catalog~).samples.is_empty())
  for text in ["s(\"ping\")", "note(\"A4\").s(\"piano_c4\")"] {
    assert_true(@mini.Draft(text, catalog~).state().diagnostic() is Some(_))
  }
  assert_true(@mini.Draft("s(\"bd\")", catalog~).state().diagnostic() is None)
}

///|
test "project samples mix with built-in sounds and follow note pitches" {
  let catalog = rain_catalog()
  let hits = "s(\"bd rain_1 ping\")"
  let notes = "note(\"C4 E4 G4\").s(\"bass rain_1 ping\")"
  inspect(
    sound_names(query_one_cycle(@mini.parse(hits, catalog~))),
    content="bd rain_1:53 ping:69",
  )
  inspect(
    sound_names(query_one_cycle(@mini.parse(notes, catalog~))),
    content="bass:60 rain_1:64 ping:67",
  )
  assert_true(
    @mini.vocabulary(catalog~).samples.iter().any(term => term.name == "rain_1"),
  )
  assert_false(
    @mini.vocabulary().samples.iter().any(term => term.name == "rain_1"),
  )
  assert_false(@mini.methods_after(hits, catalog~).is_empty())
  assert_true(@mini.methods_after(hits).is_empty())
  ignore(@mini.project_notation_nodes("drum", "bd rain_1", catalog~))
  for text in [hits, notes] {
    guard @mini.Draft(text).state().diagnostic() is Some(diagnostic) else {
      fail("project name leaked into default catalog")
    }
    assert_true(diagnostic.problem().to_string().contains("'rain_1'"))
  }
}

///|
test "edits, playback admission and wire validation resolve the same project atoms" {
  let catalog = rain_catalog()
  let draft = @mini.Draft("s(\"rain\")", catalog~)
  assert_true(draft.state().diagnostic() is Some(_))
  let window = @pattern.QueryWindow::from_span(@time.Rational::from_int(1)).unwrap()
  assert_true(draft.check_playback_within(window) is Err(_))
  let tx = @mini.EditTransaction::EditTransaction(
    base=draft.state().version(),
    edits=[@mini.TextEdit::TextEdit(from=7, to=7, inserted="_1")],
  )
  guard draft.edit(tx) is Ok(state) &&
    state.diagnostic() is None &&
    draft.prepare_playback() is Ok(input) else {
    fail("correcting a project name should repair the draft")
  }
  let wire = input.encode_wire()
  guard @mini.PlaybackInput::decode_wire(wire, catalog~) is Ok(decoded) else {
    fail("project source map should validate")
  }
  assert_true(draft.check_playback_within(window) is Ok(_))
  let arc = cycle_span(0, 1)
  let hit = wire_test_snapshot(decoded).query(arc)[0]
  assert_true(draft.locate_origin(hit.origin()) is Located(_, _))
  assert_eq(pitch_of(hit.event().value), Some(53.0))
  // The receiver supplies the root: no catalog metadata is transported.
  guard @mini.PlaybackInput::decode_wire(wire, catalog=rain_catalog(root=70.0))
    is Ok(other) else {
    fail("receiver should recognize the same names")
  }
  assert_eq(other.encode_wire(), wire)
  assert_eq(
    pitch_of(wire_test_snapshot(other).query(arc)[0].event().value),
    Some(70.0),
  )
  assert_eq(
    pitch_of(wire_test_snapshot(input).query(arc)[0].event().value),
    Some(53.0),
  )
  guard draft.reset("note(\"C4\").s(\"rain_1\")") is Ok(reset) else {
    fail("reset failed")
  }
  assert_true(reset.diagnostic() is None)
}

///|
test "song bindings and section notation share the text input catalog" {
  let catalog = rain_catalog()
  let text = "let fx = s(\"rain_1\"); song(section(\"a\",1,fx + note(\"A4\").s(\"rain_1\")),part(\"p\",\"a\"))"
  ignore(@mini.parse_song(text, catalog~))
  let wire : Json = { "schema": 2, "text": Json(text) }
  guard @mini.PlaybackInput::decode_wire(wire.stringify(), catalog~)
    is Ok(decoded) else {
    fail("text wire rejected")
  }
  for input in [@mini.PlaybackInput::text(text, catalog~), decoded] {
    guard input.lower() is Song(song, _) else { fail("expected a song") }
    inspect(
      sound_names(song_events(song, cycle_span(0, 1))),
      content="rain_1:53 rain_1:69",
    )
  }
}

///|
test "song origins survive catalog extension but a different tuning cannot replace the layout" {
  let text = "let fx = s(\"bd\"); song(section(\"a\",1,fx),part(\"p\",\"a\"))"
  let draft = @mini.Draft(text)
  let input = draft.prepare_playback().unwrap()
  guard input.lower() is Song(song, _) else { fail("expected a song") }
  let origin = song.entries()[0].content().query(cycle_span(0, 1))[0].origin()
  let state = draft.extend_catalog(rain_catalog()).unwrap()
  assert_true(draft.locate_origin(origin) is Located(_, [_]))
  assert_eq(
    draft.extend_catalog(rain_catalog()).unwrap().version(),
    state.version(),
  )
  assert_true(
    draft.extend_catalog(rain_catalog(root=70.0)) is Err(InvalidEdit(_)),
  )
  assert_true(
    draft.extend_catalog(@sound.Catalog::standard()) is Err(InvalidEdit(_)),
  )
  assert_eq(draft.state().version(), state.version())
  assert_eq(
    draft.catalog().resolve("rain_1").unwrap().root_pitch().midi(),
    53.0,
  )
}

///|
test "sample root accepts exactly one MIDI pitch in range" {
  assert_eq(@mini.sample_root("C-1").unwrap().midi(), 0.0)
  assert_eq(@mini.sample_root("G9").unwrap().midi(), 127.0)
  assert_eq(@mini.sample_root(" Bb ").unwrap().midi(), 70.0)
  assert_eq(@mini.sample_root("60.5").unwrap().midi(), 60.5)
  for
    text in [
      "", "~", "C10", "-1", "127.1", "C4 D4", "C4*2", "[60]", "60x", "NaN",
    ] {
    assert_eq(@mini.sample_root(text), None, msg=text)
  }
}
