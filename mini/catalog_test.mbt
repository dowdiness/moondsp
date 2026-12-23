///|
fn rain_catalog(root~ : Double = 53.0) -> @sound.Catalog raise {
  @sound.Catalog::standard().add_sample("rain_1", root=@pitch.RootPitch(root))
}

///|
test "sample requirements follow only the played definitions and reuse shared samples" {
  let source =
    #|let unused = s("piano_c4");
    #|let phrase = s("bd ping rain_1 ping") + note("C4 E4").s("rain_1 mbira_e3");
    #|song(section("a",1,phrase),part("a1","a"),part("a2","a"))
  let window = @pattern.QueryWindow::from_span(@time.Rational::from_int(1)).unwrap()
  let draft = @mini.Draft(source, catalog=rain_catalog())
  guard draft.check_playback_within(window) is Ok(info) else {
    fail("the score should be playable")
  }
  assert_eq(info.samples().map(sample => sample.name()), [
    "ping", "rain_1", "mbira_e3",
  ])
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
    sound_names(@mini.parse(hits, catalog~).events()),
    content="bd rain_1:53 ping:69",
  )
  inspect(
    sound_names(@mini.parse(notes, catalog~).events()),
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
      sound_names(snapshot_song_events(song, cycle_span(0, 1))),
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
  assert_eq(draft.catalog().sample("rain_1").unwrap().root_pitch().midi(), 53.0)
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

///|
test "waveform requirements agree with attacks over two complete cycles" {
  // All clocks in this table repeat within two cycles. An event carried
  // into the next cycle is a continuation, with no new sample choice.
  let arc = cycle_span(0, 2)
  let window = @pattern.QueryWindow::from_span(@time.Rational(1, 128)).unwrap()
  for notes in ["C4", "~ E4", "C4 E4", "C4(3,8)"] {
    for change in ["", ".fast(2)", ".iter(2)", ".slow(2).every(2,rev())"] {
      for choices in ["ping ~", "ping piano_c4", "[ping burst]/2", "bass(4,4)"] {
        let source = "let a = note(\"\{notes}\").s(\"burst\"); a\{change}.s(\"\{choices}\")"
        guard @mini.Draft(source).check_playback_within(window) is Ok(info) else {
          fail("could not check \{source}")
        }
        let expected : Set[String] = Set([])
        for event in @mini.parse(source).events(during=arc) {
          if event.whole is Some(whole) &&
            event.part.contains(whole.begin) &&
            event.value.sound is Play(sample, ..) {
            expected.insert(sample.name())
          }
        }
        let samples = info.samples()
        assert_eq(samples.length(), expected.length(), msg=source)
        for sample in samples {
          assert_true(expected.contains(sample.name()), msg=source)
        }
      }
    }
  }
}

///|
test "parsed Mini pattern rejects foreign catalog sample with same name and slot but different root pitch" {
  let foreign_catalog = @sound.Catalog::standard().add_sample(
    "reviewclip",
    root=@pitch.RootPitch(12.0),
  )
  let playback_catalog = @sound.Catalog::standard().add_sample(
    "reviewclip",
    root=@pitch.RootPitch(60.0),
  )
  let window = @pattern.QueryWindow::from_span(@time.Rational::from_int(1)).unwrap()
  let request = @compiled.Request(window~, hz=48000, pools=[])
  let foreign_sample = foreign_catalog.sample("reviewclip").unwrap()
  let score_pat = @score.sample(foreign_sample)
  let from_score = Ok(
    @mini.PreparedScore::from_pattern(score_pat, catalog=playback_catalog).compile(
      request,
    ),
  ) catch {
    error => Err(error)
  }
  assert_true(from_score is Err(Mistake(_, _)))
  let mini_pat = @mini.parse("s(\"reviewclip\")", catalog=foreign_catalog)
  let from_mini = Ok(
    @mini.PreparedScore::from_pattern(mini_pat, catalog=playback_catalog).compile(
      request,
    ),
  ) catch {
    error => Err(error)
  }
  assert_true(from_mini is Err(Mistake(_, _)))
  let mini_voice_pat = @mini.parse(
    "note(\"60\").s(\"reviewclip\")",
    catalog=foreign_catalog,
  )
  let from_mini_voice = Ok(
    @mini.PreparedScore::from_pattern(mini_voice_pat, catalog=playback_catalog).compile(
      request,
    ),
  ) catch {
    error => Err(error)
  }
  assert_true(from_mini_voice is Err(Mistake(_, _)))
}

///|
test "a draft learns instruments added after it was written" {
  let catalog = @sound.Catalog::standard().add_instrument("reed")
  let draft = @mini.Draft("note(\"c4\").s(\"reed\")")
  assert_true(draft.state().diagnostic() is Some(_))
  guard draft.extend_catalog(catalog) is Ok(state) else {
    fail("the catalog extends the standard one")
  }
  assert_true(state.diagnostic() is None)
  // Hearing that nothing changed leaves the draft as it is.
  guard draft.extend_catalog(catalog) is Ok(same) else {
    fail("the same catalog is accepted")
  }
  assert_eq(same.version(), state.version())
}
