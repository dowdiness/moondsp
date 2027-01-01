///|
fn rain_catalog(root~ : Double = 53.0) -> @palette.Catalog raise {
  @palette.Catalog::standard().add_sample("rain_1", root="\{root}")
}

///|
test "sample requirements follow only the played definitions and reuse shared samples" {
  let source =
    #|let unused = s("piano_c4");
    #|let phrase = s("bd ping rain_1 ping") + note("C4 E4").s("rain_1 mbira_e3");
    #|song(section("a",1,phrase),part("a1","a"),part("a2","a"))
  let window = @pattern.QueryWindow::from_span(@time.Rational::from_int(1)).unwrap()
  let draft = @mini.Draft(source, catalog=rain_catalog())
  guard draft.check_playback_within(window) is Ok({ info, .. }) else {
    fail("the score should be playable")
  }
  assert_eq(info.samples().map(sample => sample.sound.name()), [
    "ping", "rain_1", "mbira_e3",
  ])
}

///|
test "a name is looked up only in the catalog it is given" {
  let catalog = rain_catalog()
  for text in ["s(\"rain_1\")", "note(\"A4\").s(\"rain_1\")"] {
    assert_true(@mini.Draft(text, catalog~).state().diagnostic() is None)
    assert_true(@mini.Draft(text).state().diagnostic() is Some(_))
  }
}

///|
test "project samples mix with built-in sounds and follow note pitches" {
  let catalog = rain_catalog()
  let hits = "s(\"bd rain_1 ping\")"
  let notes = "note(\"C4 E4 G4\").s(\"bass rain_1 ping\")"
  inspect(
    sound_names(@mini.parse(hits, catalog~).events()),
    content="bd:60 rain_1:53 ping:69",
  )
  inspect(
    sound_names(@mini.parse(notes, catalog~).events()),
    content="bass:60 rain_1:64 ping:67",
  )
  assert_true(
    @mini.vocabulary(catalog~).sounds.iter().any(term => term.name == "rain_1"),
  )
  assert_false(
    @mini.vocabulary().sounds.iter().any(term => term.name == "rain_1"),
  )
  assert_false(@mini.methods_after(hits, catalog~).is_empty())
  assert_true(@mini.methods_after(hits).is_empty())
  ignore(@mini.project_notation("sound", "bd rain_1", catalog~))
  for text in [hits, notes] {
    guard @mini.Draft(text).state().diagnostic() is Some(diagnostic) else {
      fail("project name leaked into default catalog")
    }
    assert_true(diagnostic.problem.to_string().contains("'rain_1'"))
  }
}

///|
test "edits, playback admission and another instance resolve the same project atoms" {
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
    draft.playback_input() is Ok(input) else {
    fail("correcting a project name should repair the draft")
  }
  let identities = input.identities()
  let decoded = @mini.PlaybackInput::identified(
    "s(\"rain_1\")",
    identities,
    catalog~,
  )
  assert_true(draft.check_playback_within(window) is Ok(_))
  let arc = cycle_span(0, 1)
  let hit = query_program(wire_test_program(decoded), arc)[0]
  assert_true(locate_event(draft, hit) is Located(_, _))
  assert_eq(pitch_of(hit.value), 53.0)
  // The receiver supplies the root: no catalog metadata is transported.
  let other = @mini.PlaybackInput::identified(
    "s(\"rain_1\")",
    identities,
    catalog=rain_catalog(root=70.0),
  )
  assert_eq(other.identities(), identities)
  assert_eq(
    pitch_of(query_program(wire_test_program(other), arc)[0].value),
    70.0,
  )
  assert_eq(
    pitch_of(query_program(wire_test_program(input), arc)[0].value),
    53.0,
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
  let prog = @mini.PlaybackInput::text(text, catalog~).reader()
  inspect(
    snapshot_sound_names(query_program(prog, cycle_span(0, 1))),
    content="rain_1:53 rain_1:69",
  )
}

///|
test "song origins survive catalog extension but a different tuning cannot replace the layout" {
  let text = "let fx = s(\"bd\"); song(section(\"a\",1,fx),part(\"p\",\"a\"))"
  let draft = @mini.Draft(text)
  let input = draft.playback_input().unwrap()
  let prog = input.reader()
  let origin = TestOrigin::from_event(query_program(prog, cycle_span(0, 1))[0])
  let state = draft.extend_catalog(rain_catalog()).unwrap()
  assert_true(origin.locate_in(draft) is Located(_, [_]))
  assert_eq(
    draft.extend_catalog(rain_catalog()).unwrap().version(),
    state.version(),
  )
  assert_true(
    draft.extend_catalog(rain_catalog(root=70.0)) is Err(InvalidEdit(_)),
  )
  assert_true(
    draft.extend_catalog(@palette.Catalog::standard()) is Err(InvalidEdit(_)),
  )
  assert_eq(draft.state().version(), state.version())
  assert_eq(draft.catalog().find("rain_1").unwrap().root.midi, 53.0)
}

///|
test "sample root accepts exactly one MIDI pitch in range" {
  assert_eq(@pitch.RootPitch::parse("C-1").unwrap().midi, 0.0)
  assert_eq(@pitch.RootPitch::parse("G9").unwrap().midi, 127.0)
  assert_eq(@pitch.RootPitch::parse(" Bb ").unwrap().midi, 70.0)
  assert_eq(@pitch.RootPitch::parse("60.5").unwrap().midi, 60.5)
  for
    text in [
      "", "~", "C10", "-1", "127.1", "C4 D4", "C4*2", "[60]", "60x", "NaN",
    ] {
    assert_eq(@pitch.RootPitch::parse(text), None, msg=text)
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
        guard @mini.Draft(source).check_playback_within(window)
          is Ok({ info, .. }) else {
          fail("could not check \{source}")
        }
        let expected : Set[String] = Set([])
        for event in @mini.parse(source).events(during=arc) {
          if event.part.contains(event.whole.start) &&
            event.value.note.sound.kind is Sample {
            expected.insert(event.value.note.sound.name())
          }
        }
        let samples = info.samples()
        assert_eq(samples.length(), expected.length(), msg=source)
        for sample in samples {
          assert_true(expected.contains(sample.sound.name()), msg=source)
        }
      }
    }
  }
}

///|
test "parsed Mini pattern rejects foreign catalog sample with same name and slot but different root pitch" {
  let foreign_catalog = @palette.Catalog::standard().add_sample(
    "reviewclip",
    root="12",
  )
  let playback_catalog = @palette.Catalog::standard().add_sample(
    "reviewclip",
    root="60",
  )
  let window = @pattern.QueryWindow::from_span(@time.Rational::from_int(1)).unwrap()
  let request = @compiled.Request(window~, hz=48000, pools=[])
  let foreign_sample = foreign_catalog.find("reviewclip").unwrap()
  let score_pat = @score.play(foreign_sample)
  let from_score = Ok(
    @song.from_pattern(score_pat, catalog=playback_catalog).compile(request),
  ) catch {
    error => Err(error)
  }
  assert_true(from_score is Err(@song.SongProblem::Invalid(_, _)))
  let mini_pat = @mini.parse("s(\"reviewclip\")", catalog=foreign_catalog)
  let from_mini = Ok(
    @song.from_pattern(mini_pat, catalog=playback_catalog).compile(request),
  ) catch {
    error => Err(error)
  }
  assert_true(from_mini is Err(@song.SongProblem::Invalid(_, _)))
  let mini_voice_pat = @mini.parse(
    "note(\"60\").s(\"reviewclip\")",
    catalog=foreign_catalog,
  )
  let from_mini_voice = Ok(
    @song.from_pattern(mini_voice_pat, catalog=playback_catalog).compile(
      request,
    ),
  ) catch {
    error => Err(error)
  }
  assert_true(from_mini_voice is Err(@song.SongProblem::Invalid(_, _)))
}

///|
/// Two host instruments. `reed` is rooted at C3.
fn host_catalog() -> @palette.Catalog raise {
  @palette.Catalog::standard()
  .add_instrument("tick")
  .add_instrument("reed", root=@pitch.RootPitch(48.0))
}

///|
test "s plays an instrument at its root pitch, as the note form does" {
  let catalog = host_catalog()
  for
    case in [
      ("s(\"tick*8\")", "note(\"c4*8\").s(\"tick\")"),
      ("s(\"bass\")", "note(\"c2\").s(\"bass\")"),
      ("s(\"bd reed\")", "note(\"c4 c3\").s(\"bd reed\")"),
      ("s(\"reed\").transpose(3)", "note(\"c3\").s(\"reed\").transpose(3)"),
      ("s(\"tick(3,8) ~ tick@2\")", "note(\"c4(3,8) ~ c4@2\").s(\"tick\")"),
      (
        "s(\"tick tick*2\").rev().gain(\"0.6 0.2\")", "note(\"c4 c4*2\").s(\"tick\").rev().gain(\"0.6 0.2\")",
      ),
      (
        "let hat = s(\"tick ~\"); hat.every(2, fast(2))", "let hat = note(\"c4 ~\").s(\"tick\"); hat.every(2, fast(2))",
      ),
    ] {
    let query = (text : String) => {
      @mini.parse(text, catalog~).events(during=cycle_span(0, 4))
    }
    let written = query(case.0)
    let expected = query(case.1)
    assert_true(!expected.is_empty())
    assert_eq(written.length(), expected.length())
    for i, event in written {
      assert_eq(event.whole, expected[i].whole)
      assert_eq(event.part, expected[i].part)
      assert_eq(event.value.note, expected[i].value.note)
      assert_eq(event.value.controls, expected[i].value.controls)
    }
  }
  inspect(
    sound_names(@mini.parse("s(\"bd tick*2 ping\")", catalog~).events()),
    content="bd:60 tick:60 tick:60 ping:69",
  )
}

///|
test "a dropped hit is dropped wherever the score is read" {
  let catalog = host_catalog()
  let text = "s(\"tick?*8\")"
  let span = cycle_span(0, 4)
  let parsed = @mini.parse(text, catalog~).events(during=span)
  assert_true(parsed.length() > 0 && parsed.length() < 32)
  guard @mini.Draft(text, catalog~).playback_input() is Ok(input) else {
    fail("should play")
  }
  let played = query_program(wire_test_program(input), span)
  assert_eq(played.map(event => event.part), parsed.map(event => event.part))
}

///|
test "song sections play an instrument by name" {
  let catalog = host_catalog()
  let text = "let hat = s(\"tick*2\"); song(section(\"a\",1,hat + s(\"bd\")),part(\"p\",\"a\"))"
  let prog = @mini.PlaybackInput::text(text, catalog~).reader()
  let names = snapshot_sound_names(query_program(prog, cycle_span(0, 1)))
  assert_eq(names.split(" ").filter(n => n == "tick:60").count(), 2)
}

///|
test "an instrument of the host is written like any other sound" {
  let catalog = host_catalog()
  inspect(
    sound_names(
      @mini.parse("s(\"tick bd\").transpose(3).s(\"reed ~\")", catalog~).events(),
    ),
    content="reed:63 bd:63",
  )
  let methods = text => {
    @mini.methods_after(text, catalog~).map(call => call.name)
  }
  assert_eq(methods("s(\"tick\")"), methods("note(\"c4\")"))
  ignore(@mini.project_notation("sound", "bd tick*2 bass", catalog~))
}

///|
test "hits of an instrument keep their place in the text" {
  let catalog = host_catalog()
  let text = "s(\"bd tick*2\")"
  let draft = @mini.Draft(text, catalog~)
  guard draft.playback_input() is Ok(input) else { fail("should play") }
  let there = @mini.PlaybackInput::identified(
    text,
    input.identities(),
    catalog~,
  )
  for each in [input, there] {
    let hits = query_program(wire_test_program(each), cycle_span(0, 1))
    let places = hits.map(hit => {
      guard locate_event(draft, hit) is Located(at, _) else {
        fail("every hit has a place")
      }
      text[at.start:at.end].to_owned()
    })
    assert_eq(places, ["bd", "tick", "tick"])
  }
}

///|
test "a draft learns instruments added after it was written" {
  let catalog = @palette.Catalog::standard().add_instrument("reed")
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

///|
test "a score cannot name a sound of another catalog" {
  let reed = @palette.Catalog::standard()
    .add_instrument("reed")
    .find("reed")
    .unwrap()
  // The same slot, another waveform.
  let rain = rain_catalog().find("rain_1").unwrap()
  let hail = @palette.Catalog::standard().add_sample("hail", root="53")
  assert_eq(hail.find("hail").unwrap().code(), rain.code())
  try @song.from_pattern(@score.play(rain), catalog=hail) catch {
    @song.SongProblem::Invalid(_, message) =>
      assert_eq(message, "sound 'rain_1' is from another catalog")
    error => raise error
  } noraise {
    _ => fail("a foreign sample was accepted")
  }
  for
    catalog in [
      @palette.Catalog::standard(),
      @palette.Catalog::standard().add_instrument("tick"),
      @palette.Catalog::standard().add_instrument(
        "reed",
        root=@pitch.RootPitch(48.0),
      ),
    ] {
    let request = @compiled.Request(
      window=@pattern.QueryWindow::from_span(@time.Rational::from_int(1)).unwrap(),
      hz=48000,
      pools=[],
    )
    for score in [@score.play(reed), @score.play(reed, pitch=60)] {
      let result = Ok(@song.from_pattern(score, catalog~).compile(request)) catch {
        error => Err(error)
      }
      guard result is Err(@song.SongProblem::Invalid(_, message)) else {
        fail("a foreign instrument was accepted")
      }
      assert_eq(message, "sound 'reed' is from another catalog")
    }
  }
}

///|
/// The standard bank, whose `name` declares `controls`, or a new instrument.
fn catalog_with(
  name : String,
  controls : Array[(String, Double)],
) -> @palette.Catalog raise {
  let table = @palette.ControlTableBuilder()
  for control in controls {
    ignore(
      table.add(control.0, ownership=VoiceOnset, max=control.1, default=0.0),
    )
  }
  let standard = @palette.Catalog::standard()
  guard standard.find(name) is Some(sound) else {
    return standard.add_instrument(name, controls=table.finish())
  }
  let controls = table.finish()
  standard.with_controls(slot => {
    if standard.instruments()[slot].sound == sound {
      (controls, Parts)
    } else {
      ([], Parts)
    }
  })
}

///|
test "a control is never read as another one of the same number" {
  let hard = catalog_with("plate", [("hardness", 1.0)])
  let score = @mini.parse(
    "note(\"60\").s(\"plate\").param(\"hardness\", 0.9)",
    catalog=hard,
  )
  let accepts = catalog => {
    try @song.from_pattern(score, catalog~) catch {
      @song.SongProblem::Invalid(_, message) => message
      error => raise error
    } noraise {
      _ => "accepted"
    }
  }
  assert_eq(accepts(hard), "accepted")
  // A bank may declare more, but not another control in its place.
  assert_eq(
    accepts(catalog_with("plate", [("hardness", 1.0), ("shimmer", 1.0)])),
    "accepted",
  )
  for
    other in [
      catalog_with("plate", [("shimmer", 1.0)]),
      catalog_with("plate", []),
    ] {
    assert_eq(
      accepts(other),
      "this catalog does not declare the same control 'hardness'",
    )
  }
}

///|
test "a sound means the same in every bank, whatever its patch declares" {
  let standard = @palette.Catalog::standard()
  let bank = catalog_with("bass", [("cutoff", 1.0)])
  assert_eq(bank.find("bass"), Some(@palette.bass))
  assert_true(bank.contains(@palette.bass) && standard.contains(@palette.bass))
  // The layouts differ all the same: a score read with one may set `cutoff`.
  assert_false(standard.extends_layout(bank))
  assert_false(bank.extends_layout(standard))
  assert_true(
    @mini.Draft("s(\"bass\")", catalog=standard).extend_catalog(bank) is Err(_),
  )
  // Taking the sound from elsewhere does not let its control through.
  let cutoff = bank.declared("cutoff", on=[@palette.bass]).unwrap()
  let score = @score.Pattern::from_expr(
    @score.PatternExpr(
      Control(
        @score.play(@palette.bass).expr(),
        Declared(cutoff),
        Leaf(Value(0.9)),
      ),
    ),
  )
  let refusal = catalog => {
    try @song.from_pattern(score, catalog~) catch {
      @song.SongProblem::Invalid(_, message) => message
      error => raise error
    } noraise {
      _ => "accepted"
    }
  }
  assert_eq(refusal(bank), "accepted")
  for
    other in [
      standard,
      catalog_with("bass", [("drive", 1.0)]),
      catalog_with("bass", [("cutoff", 0.5)]),
    ] {
    assert_eq(
      refusal(other),
      "this catalog does not declare the same control 'cutoff'",
    )
  }
}

///|
test "notes and chords take the controls of the default sound" {
  let catalog = catalog_with("triangle", [("hardness", 1.0)])
  for source in ["note(\"60\")", "chord(\"C\")", "s(\"triangle\")"] {
    let score = @mini.parse("\{source}.param(\"hardness\", 0.9)", catalog~)
    for event in score.events() {
      assert_eq(event.value.note.sound, @palette.triangle)
    }
    ignore(@song.from_pattern(score, catalog~))
  }
}

///|
fn problem_in(text : String, catalog : @palette.Catalog) -> String? raise {
  @mini.Draft(text, catalog~)
  .state()
  .diagnostic()
  .map(found => found.problem.to_string())
}

///|
fn level_up_to(max : Double) -> ReadOnlyArray[@palette.ControlSpec] raise {
  let table = @palette.ControlTableBuilder()
  ignore(table.add("level", ownership=VoiceOnset, max~, default=0.0))
  table.finish()
}

///|
/// Every value that the onsets of the first cycles have on `level`, next to the
/// sound that plays.
fn levels(
  text : String,
  catalog : @palette.Catalog,
) -> Array[(String, Double?)] raise {
  let slice = @mini.capture_pattern(
    text,
    @pattern.QueryWindow::for_cycles(@time.CycleCount(12)),
    catalog~,
  )
  slice.onsets
  .iter()
  .map(onset => {
    let sound = onset.note.sound
    let level = catalog
      .instrument(sound)
      .bind(instrument => instrument.control("level"))
      .bind(spec => onset.controls.get(spec.key.in_bank(sound.code())))
    (sound.name(), level)
  })
  .collect()
}

///|
test "param reaches every sound that plays, whatever happens to it later" {
  let catalog = @palette.Catalog::standard()
    .add_instrument("chime", controls=level_up_to(1.0))
    .add_instrument("gong", controls=level_up_to(1.0))
  let earlier = [
    "note(\"60\")", "note(\"60?\")", "note(\"60 62\")", "note(\"[60 ~ 62]/3\")",
    "note(\"60\").slice(2, \"0 1\")", "s(\"gong\")", "s(\"gong(3,8)\")",
  ]
  let chosen = [
    "chime", "chime gong", "chime ~", "chime?", "[chime gong]/2", "chime/3",
  ]
  let changes = [
    "", ".rev()", ".iter(2)", ".ply(2)", ".fast(3)", ".slow(2)", ".loopCycle(1)",
    ".loopCycle(3)", ".every(2, rev())", ".slow(2).loopCycle(1)",
  ]
  let heard : Map[String, Int32] = Map([])
  for source in earlier {
    for sounds in chosen {
      for before in changes {
        for after in [".rev()", ".slow(2)", ".ply(2)", ".loopCycle(1)"] {
          let text = "\{source}.s(\"gong\").s(\"\{sounds}\")\{before}.param(\"level\", 0.9)\{after}"
          for each in levels(text, catalog) {
            assert_eq(each.1, Some(0.9), msg="\{text}: \{each.0}")
            heard[each.0] = heard.get_or_default(each.0, 0) + 1
          }
        }
      }
    }
  }
  assert_true(heard["chime"] > 1000 && heard["gong"] > 1000)
}

///|
test "param goes by the sounds that are written" {
  let catalog = @palette.Catalog::standard()
    .add_instrument("soft", controls=level_up_to(0.5))
    .add_instrument("loud", controls=level_up_to(1.0))
  let problem = text => problem_in(text, catalog)
  // A later `.s` with a layer that has no gap always replaces the sound.
  for later in ["loud", "loud,~", "loud loud*2"] {
    assert_eq(
      problem("note(\"60\").s(\"soft\").s(\"\{later}\").param(\"level\", 0.9)"),
      None,
    )
  }
  // With gaps it may not. Layers are judged one by one, and when each note
  // falls is not considered.
  for
    text in [
      "note(\"60 62\").s(\"soft\").s(\"loud ~\")", "note(\"60\").s(\"soft\").s(\"loud ~\")",
      "note(\"60\").s(\"soft\").s(\"loud?\")", "note(\"60\").s(\"soft\").s(\"loud(3,8)\")",
      "note(\"60\").s(\"soft\").s(\"~ loud,loud ~\")", "s(\"soft\").gate(0)",
    ] {
    assert_true(
      problem("\{text}.param(\"level\", 0.9)")
      .unwrap()
      .contains(
        "control 'level' on instrument 'soft' expects a value between 0 and 0.5, got 0.9",
      ),
    )
  }
  // Silencing the notes keeps the rest of the line valid, and checked.
  assert_eq(problem("note(\"~\").s(\"loud\").param(\"level\", 0.9)"), None)
  for
    wrong in [
      "param(\"levle\", 0.9)", "param(\"level\", 2)", "param(\"level\", \"[0.5\")",
    ] {
    assert_true(problem("note(\"~\").s(\"loud\").\{wrong}") is Some(_))
  }
  // A rhythm without a pulse erases its word.
  assert_eq(
    problem("stack(s(\"soft(0,4)\"), s(\"loud\")).param(\"level\", 0.9)"),
    None,
  )
  // Without a sound there is no control to find.
  for text in ["silence()", "s(\"~\")", "s(\"loud(0,4)\")"] {
    assert_true(
      problem("\{text}.param(\"level\", 0.5)")
      .unwrap()
      .contains("'level' follows a pattern that plays no sound"),
    )
  }
}

///|
test "param reads a shared phrase once" {
  let catalog = catalog_with("chime", [("level", 1.0)])
  // Each `.every` writes the phrase before it twice. Followed one by one, the
  // copies would never end.
  let doubled = ".every(2, rev())".repeat(30)
  assert_eq(
    problem_in("s(\"chime\")\{doubled}.param(\"level\", 0.9)", catalog),
    None,
  )
}

///|
test "a declared control belongs to one sound" {
  let declared = level_up_to(1.0)
  let standard = @palette.Catalog::standard()
  let plate_bank = standard.add_instrument("plate", controls=declared)
  let other_bank = standard.add_instrument("other", controls=declared)
  let plate = plate_bank.find("plate").unwrap()
  let other = other_bank.find("other").unwrap()
  // The same declaration in the same place, so only the sound tells them apart.
  assert_eq(
    plate_bank.instrument(plate).unwrap().control("level"),
    other_bank.instrument(other).unwrap().control("level"),
  )
  let refusal = (bank : @palette.Catalog, sound : @palette.Sound) => {
    let level = bank.declared("level", on=[sound]).unwrap()
    let score = @score.Pattern::from_expr(
      @score.PatternExpr(
        Control(@score.play(other).expr(), Declared(level), Leaf(Value(0.9))),
      ),
    )
    try @song.from_pattern(score, catalog=other_bank) catch {
      @song.SongProblem::Invalid(_, message) => message
      error => raise error
    } noraise {
      _ => "accepted"
    }
  }
  assert_eq(refusal(other_bank, other), "accepted")
  assert_eq(
    refusal(plate_bank, plate),
    "this catalog does not declare the same control 'level'",
  )
}

///|
test "param is one step of a pattern, however many instruments it sets" {
  let mut catalog = @palette.Catalog::standard()
  let names = Array::makei(33, i => "a\{i}")
  for name in names {
    catalog = catalog.add_instrument(name, controls=level_up_to(1.0))
  }
  // Counted once for each instrument, these would be 7,920 nested steps.
  let steps = ".param(\"level\", 0)".repeat(20)
  let chained = Array::makei(12, i => "let p\{i + 1} = p\{i}\{steps};").join("")
  let source = "let p0 = note(\"60\").s(\"\{names.join(" ")}\"); \{chained}"
  assert_true(
    @mini.Draft("\{source} silence()", catalog~).state().diagnostic() is None,
  )
  let played = "note(\"60\").s(\"\{names.join(" ")}\")\{".param(\"level\", 0.5)".repeat(20)}"
  assert_true(levels(played, catalog).all(onset => onset.1 == Some(0.5)))
  // Those between the first and the last one it sets are left alone.
  let some = levels(
    "s(\"a3*2 a30*2\").param(\"level\", 0.5).s(\"~ a20 ~ a31\")", catalog,
  )
  assert_eq(some[:4].to_owned(), [
    ("a3", Some(0.5)),
    ("a20", None),
    ("a30", Some(0.5)),
    ("a31", None),
  ])
}

///|
test "param on a stack goes by the sounds of the whole stack, named or not" {
  let catalog = @palette.Catalog::standard()
    .add_instrument("a", controls=level_up_to(1.0))
    .add_instrument("b", controls=level_up_to(1.0))
  let layers = "stack(s(\"a\"), s(\"b\"))"
  for later in ["", ".s(\"b\")", ".s(\"a b\")", ".rev().s(\"b ~\")"] {
    let step = ".param(\"level\", 0.9)\{later}"
    let written = levels("\{layers}\{step}", catalog)
    assert_true(written.all(onset => onset.1 == Some(0.9)))
    assert_eq(written, levels("let both = \{layers}; both\{step}", catalog))
  }
}

///|
test "random drops do not depend on how a bank numbers its controls" {
  let drops = (controls : Array[(String, Double)]) => {
    let catalog = catalog_with("triangle", controls)
    [
      for
        value in [
          "0.5", "\"0.1 0.9\"", "sine.range(0.1, 0.9)", "sine.range(0.1, 0.9).slow(2)",
        ] => {
        @mini.parse(
          "note(\"60*8\").param(\"level\", \{value}).degradeBy(0.5)",
          catalog~,
        )
        .events()
        .map(event => event.whole)
      }
    ]
  }
  let first = drops([("level", 1.0), ("tone", 1.0)])
  assert_true(first.all(kept => kept.length() is (1..<8)))
  assert_eq(first, drops([("tone", 1.0), ("level", 1.0)]))
}

///|
test "a declared control may have the name of a control of every sound" {
  let catalog = catalog_with("triangle", [("gain", 1.0)])
  let controls = text => {
    let events = @mini.parse(text, catalog~).events()
    let event = events[0]
    let own = catalog
      .instrument(@palette.triangle)
      .unwrap()
      .control("gain")
      .unwrap()
    (
      event.value.controls.get(Gain),
      event.value.controls.get(own.key.in_bank(@palette.triangle.code())),
    )
  }
  assert_eq(controls("note(\"60\").gain(0.5)"), (Some(0.5), None))
  assert_eq(controls("note(\"60\").param(\"gain\", 0.5)"), (None, Some(0.5)))
}

///|
test "ScoreInfo::samples covers degrade+loopCycle, slow+loopCycle+ply, slice, chained every, and references (#751)" {
  let window = @pattern.QueryWindow::from_span(@time.Rational(1, 128)).unwrap()
  let must_include_ping = [
    "note(\"60?\").s(\"ping\").loopCycle(3)", "s(\"ping?\").loopCycle(3)", "note(\"60\").s(\"ping\").slow(2).loopCycle(1).ply(2)",
    "note(\"60\").slice(2, \"0 1\").s(\"bass ping\")",
  ]
  for text in must_include_ping {
    guard @mini.Draft(text).check_playback_within(window) is Ok({ info, .. }) else {
      fail("expected playable: " + text)
    }
    assert_eq(
      info.samples().map(sample => sample.sound.name()),
      ["ping"],
      msg=text,
    )
  }

  // Deeply chained .every() must not blow up exponentially (2^24 branches if unshared).
  let buf = StringBuilder()
  buf.write_string("note(\"60\").s(\"ping\")")
  for _ in 0..<24 {
    buf.write_string(".every(2, fast(1))")
  }
  let chained_info = @mini.PlaybackInput::text(buf.to_string()).info()
  assert_eq(chained_info.samples().map(sample => sample.sound.name()), ["ping"])

  // A reference is heard through the .slice()/.s() at its use.
  let referenced =
    #|let a = note("60");
    #|let b = note("64").s("piano_c4");
    #|stack(b, a.slice(2, "0 1").s("burst ping"))
  guard @mini.Draft(referenced).check_playback_within(window)
    is Ok({ info, .. }) else {
    fail("expected playable score with references")
  }
  assert_eq(info.samples().map(sample => sample.sound.name()), [
    "piano_c4", "burst", "ping",
  ])
}

///|
test "muted earlier occurrences do not reorder sample loads (#751)" {
  let window = @pattern.QueryWindow::from_span(@time.Rational(1, 128)).unwrap()
  for
    text in [
      "s(\"ping\").gate(0) + s(\"burst ping\")", "s(\"ping\").degradeBy(1) + s(\"burst ping\")",
      "note(\"60\").s(\"bass ping\") + s(\"burst ping\")", "let x = s(\"ping\").gate(0) + s(\"burst ping\"); x",
    ] {
    guard @mini.Draft(text).check_playback_within(window) is Ok({ info, .. }) else {
      fail("expected playable: " + text)
    }
    assert_eq(
      info.samples().map(sample => sample.sound.name()),
      ["burst", "ping"],
      msg=text,
    )
  }
}

///|
test "the vocabulary has the sound of a project in place of a built-in one" {
  let catalog = @palette.Catalog::standard()
    .add_sample("crash", root="A4")
    .add_sample("piano_c4", root="A4")
    .add_instrument("bd", description="my kick")
  let sounds = @mini.vocabulary(catalog~).sounds
  assert_eq(sounds.length(), @mini.vocabulary().sounds.length())
  let described = name => {
    sounds
    .filter(term => term.name == name)
    .map(term => ToJson::to_json(term).stringify())
    .join(" ")
  }
  inspect(
    ["crash", "piano_c4", "bd", "piano_c2"].map(described).join("\n"),
    content=(
      #|{"name":"crash","description":"recorded at A4","source":"local"}
      #|{"name":"piano_c4","description":"recorded at A4","source":"local"}
      #|{"name":"bd","description":"my kick","source":"instrument"}
      #|{"name":"piano_c2","description":"grand piano, C2","source":"recorded"}
    ),
  )
  assert_true(
    @mini.parse("s(\"crash\")").events() !=
    @mini.parse("s(\"crash\")", catalog~).events(),
  )
}

///|
test "a draft plays the sounds of a project once it has them" {
  let draft = @mini.Draft("s(\"bd\") + note(\"60\") + chord(\"C\")")
  let own = @palette.Catalog::standard()
    .add_instrument("bd")
    .add_sample("triangle", root="A4")
  guard draft.extend_catalog(own) is Ok(_) else { fail("refused") }
  let events = draft_events(draft)
  assert_eq(events.length(), 5)
  for event in events {
    assert_true(own.names(event.value.note.sound))
  }
}

///|
test "a broken edit keeps the signal of a sound whose input is called as a method" {
  for
    name in [
      "range", "top", "bass", "spacing", "voiceLead", "gain", "every", "open", "jux",
      "superimpose",
    ] {
    let table = @palette.ControlTableBuilder()
    ignore(
      table.add(name, ownership=VoiceFollow, min=0.0, max=1.0, default=1.0),
    )
    let catalog = @palette.Catalog::standard().add_instrument(
      "mine",
      controls=table.finish(),
      origin=Text,
    )
    let source = "s(\"mine\").\{name}(sine)"
    let draft = @mini.Draft(source, catalog~)
    guard draft.state().version().to_json() is Array([Number(epoch, ..), _]) else {
      fail("no epoch")
    }
    let find = () => {
      for serial in 1L..<64L {
        if draft.wire_lookup().locate_signal(epoch.to_int64(), serial)
          is Some(_) {
          return Some(serial)
        }
      }
      None
    }
    let before = find()
    assert_true(before is Some(_), msg=name)
    let end = source.length()
    let edit = change => {
      assert_true(
        draft.edit(
          @mini.EditTransaction::EditTransaction(base=draft.state().version(), edits=[
            change,
          ]),
        )
        is Ok(_),
      )
    }
    edit(@mini.TextEdit::TextEdit(from=end - 1, to=end, inserted=""))
    assert_true(draft.state().diagnostic() is Some(_), msg=name)
    edit(@mini.TextEdit::TextEdit(from=end - 1, to=end - 1, inserted=")"))
    assert_true(draft.state().diagnostic() is None, msg=name)
    assert_eq(find(), before, msg=name)
  }
}

///|
test "a note has the declared controls of the instrument that plays it alone" {
  let table = @palette.ControlTableBuilder()
  ignore(table.add("level", ownership=VoiceOnset, max=1.0, default=0.0))
  let controls = table.finish()
  let catalog = @palette.Catalog::standard()
    .add_instrument("first", controls~)
    .add_instrument("second", controls~)
  // For each note, which instrument each control is for, and its value.
  let levels = (text : String) => {
    @mini.parse(text, catalog~)
    .events()
    .map(event => {
      let values = []
      event.value.controls.each((key, value) => {
        guard key is OnsetParam(0, instrument~) else {
          abort("only declared controls are set")
        }
        values.push((catalog.instruments()[instrument].sound.name(), value))
      })
      assert_eq(event.bound_controls.length(), values.length())
      values
    })
  }
  for
    case in [
      (
        "note(\"60 62\").s(\"first\").param(\"level\", 0.5).s(\"~ second\")",
        [[("first", 0.5)], []],
      ),
      (
        "note(\"60 62\").s(\"first second\").param(\"level\", 0.5)",
        [[("first", 0.5)], [("second", 0.5)]],
      ),
      (
        "note(\"60 62\").s(\"first\").param(\"level\", 0.5).s(\"~ ping\")",
        [[("first", 0.5)], []],
      ),
    ] {
    @debug.assert_eq(levels(case.0), case.1)
  }
}
