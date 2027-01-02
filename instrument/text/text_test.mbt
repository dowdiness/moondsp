// A text that is edited with sounds above its score.

///|
let bank : @sound_bank.Sounds = @presets.standard()

///|
let heading : (String, @palette.Catalog) -> @mini.Heading raise @mini.SourceProblem = @text.heading(
  bank,
)

///|
let beep : String =
  #|sound beep(pitch, open = 2000) {
  #|  output 0.4 * saw(pitch).lpf(open) * decay(0.4);
  #|}

///|
let tune : String =
  #|
  #|let tune = note("a4 ~ e5 a5"); // the tune
  #|tune.s("beep").open("500 4000").gain(sine)

///|
/// Change `old`, which is there once, to `new`.
fn change(
  draft : @mini.Draft,
  old : String,
  new : String,
) -> @mini.DraftState raise {
  let state = draft.state()
  guard state.text().find(old) is Some(from) else { fail("no '\{old}'") }
  let edit = @mini.TextEdit(from~, to=from + old.length(), inserted=new)
  let edited = draft
    .edit(@mini.EditTransaction(base=state.version(), edits=[edit]))
    .unwrap()
  assert_eq(edited.text(), state.text().replace(old~, new~))
  edited
}

///|
/// The numbers of everything that has an identity in a text that plays.
fn identities(draft : @mini.Draft) -> Array[Int64] raise {
  guard draft.playback_input() is Ok(input) else {
    fail("it does not play: \{draft.state().text()}")
  }
  input.identities()
}

///|
/// The words of the text now at the places of what `identities` number and is played.
fn words_of(draft : @mini.Draft, identities : Array[Int64]) -> Array[String] {
  let lookup = draft.wire_lookup()
  let text = draft.state().text()
  identities[1:]
  .iter()
  .filter_map(serial => {
    match lookup.locate_origin(identities[0], serial, []) {
      Located(place, _) => Some(text[place.start:place.end].to_owned())
      Unavailable(_) => None
    }
  })
  .collect()
}

///|
test "a text with sounds is one text" {
  let draft = @mini.Draft(beep + tune, heading~)
  assert_true(draft.state().diagnostic() is None)
  assert_eq(draft.state().text(), beep + tune)
  assert_eq(draft.above(), beep)
  let words = words_of(draft, identities(draft))
  assert_true(words.contains("a4") && words.contains("sine"))
  let plain = @mini.Draft("s(\"bd\")", heading~)
  assert_eq(plain.above(), "")
  assert_true(plain.state().diagnostic() is None)
}

///|
test "a mistake in a sound is where it is, and the score keeps its identities" {
  for
    edit in [
      ("saw(pitch)", "saw(pich)", "pich"),
      ("0.4 *", "0.4 * )", ")"),
      ("decay(0.4);\n}", "decay(0.4);\n", "let"),
      ("2000) {", "2000) { /* ", "/*"),
      ("sound beep", "sound beep(", "("),
    ] {
    let (old, new, wrong) = edit
    let draft = @mini.Draft(beep + tune, heading~)
    let version = draft.state().version()
    let before = identities(draft)
    let words = words_of(draft, before)
    let broken = change(draft, old, new)
    guard broken.diagnostic() is Some({ problem: Mistake(at, _), .. }) else {
      fail("no mistake after \{new}")
    }
    assert_true(broken.text()[at:].has_prefix(wrong), msg="\{new} at \{at}")
    assert_eq(words_of(draft, before), words)
    assert_eq(draft.above(), beep)
    assert_true(broken.version() != version)
    ignore(change(draft, new, old))
    assert_eq(identities(draft), before)
  }
}

///|
let echo : String = "sound echo(signal, time, level = 0.6) { output signal + level * self.ago(time); }\n"

///|
let song : String =
  #|
  #|bpm(96); let b = s("beep*4").echo(0.3);
  #|song(section("a", 1, b.gain(sine)), part("one", "a"))

///|
/// Write `text` at `at` letter by letter, and give all states on the way.
fn type_in(
  draft : @mini.Draft,
  at : Int32,
  text : String,
  each : (@mini.DraftState) -> Unit raise,
) -> Unit raise {
  for i in 0..<text.length() {
    let edit = @mini.TextEdit(
      from=at + i,
      to=at + i,
      inserted=text[i:i + 1].to_owned(),
    )
    let base = draft.state().version()
    each(draft.edit(@mini.EditTransaction(base~, edits=[edit])).unwrap())
  }
}

///|
test "a sound that is written letter by letter leaves the notes where they are" {
  let more = "sound soft(pitch, open = 900) { output 0.2 * tri(pitch).lpf(open) * decay(1); }\n"
  for
    text in [
      ("", "\nlet a = note(\"a4 e5\"); a.gain(sine)"),
      (beep, tune),
      (echo + beep, song),
    ] {
    let (above, score) = text
    for at in [0, above.length()] {
      let draft = @mini.Draft(above + score, heading~)
      let before = identities(draft)
      let words = words_of(draft, before)
      type_in(draft, at, more, _ => {
        assert_eq(words_of(draft, before), words)
        assert_true(draft.above().contains(above))
      })
      let ids = identities(draft)
      assert_eq(words_of(draft, ids), words)
      // Above another sound, the first letters are a mistake in the sounds, so the
      // score is not read. Elsewhere they are one in the score, before its names.
      if at < above.length() {
        assert_eq(ids, before)
      }
    }
  }
}

///|
test "while a sound has a mistake, the score is not read, and all in it moves with the edits" {
  for score in [tune, song] {
    let draft = @mini.Draft(echo + beep + score, heading~)
    let before = identities(draft)
    // A sound is begun, the names that the score uses are gone, and all comes back.
    ignore(change(draft, "\nsound beep", "\nsound beep) sound boop"))
    ignore(change(draft, ") sound boop", ""))
    assert_eq(identities(draft), before)
    ignore(change(draft, echo, "sound "))
    ignore(change(draft, "sound sound", echo + "sound"))
    assert_eq(identities(draft), before)
  }
  // The score can be edited meanwhile.
  let draft = @mini.Draft(beep + tune, heading~)
  let before = identities(draft)
  ignore(change(draft, "saw(pitch)", "saw(pich)"))
  ignore(change(draft, "e5", "b5"))
  ignore(change(draft, "saw(pich)", "saw(pitch)"))
  let words = words_of(draft, before)
  assert_true(!words.contains("b5") && words.contains("a5"))
  assert_true(words_of(draft, identities(draft)).contains("b5"))
}

///|
test "all sounds stand above the score, and braces say what is one" {
  let late = @mini.Draft("bpm(90);\n" + beep + tune, heading~)
  guard late.state().diagnostic() is Some({ problem: Mistake(at, why), .. }) else {
    fail("a sound below a tempo")
  }
  assert_true(late.state().text()[at:].has_prefix("{\n  output"))
  assert_true(why.contains("above the score"))
  for
    score in [
      "s(\"{\")", "s(\"bd\") // {", "/* { */ s(\"bd\")", "/* {", "s(\"{",
    ] {
    assert_eq(heading(score, @palette.Catalog::standard()).above, "")
  }
}

///|
test "the score is read with the sounds as they are now" {
  let draft = @mini.Draft(beep + tune, heading~)
  let mistake_at = (state : @mini.DraftState) => {
    match state.diagnostic() {
      Some({ problem: Mistake(at, _) | Answered(at, _, _), .. }) =>
        state.text()[at:].to_owned()
      _ => ""
    }
  }
  for
    step in [
      ("open = 2000", "cut = 2000", "open) *"),
      ("lpf(open)", "lpf(cut)", "open(\""),
      (".open(", ".cut(", ""),
      ("sound beep", "sound boop", "beep\""),
      ("s(\"beep\")", "s(\"boop\")", ""),
    ] {
    let (old, new, wrong) = step
    let found = mistake_at(change(draft, old, new))
    assert_true(found.has_prefix(wrong), msg="\{new}: \{found}")
    assert_eq(found == "", wrong == "")
  }
}

///|
test "a sample has no name of any sound of the text, whatever plays that" {
  for
    sound in [
      "sound wob(pitch) { output sine(pitch) * decay(0.3); }", "sound wob(pitch, depth) { output depth * sine(pitch); }",
      "sound wob(signal) { output 0.5 * signal; }",
    ] {
    let recorded = @palette.Catalog::standard().add_sample("wob", root="60")
    let draft = @mini.Draft(sound + " s(\"bd\")", catalog=recorded, heading~)
    guard draft.state().diagnostic() is Some({ problem: Mistake(at, why), .. }) else {
      fail(sound)
    }
    assert_eq((at, why), (6, "duplicate sound name 'wob'"))
    let written = heading(sound, @palette.Catalog::standard()).catalog
    let is_refused = try {
      ignore(written.add_sample("wob", root="60"))
      false
    } catch {
      @palette.DeclarationError::RejectedName(_, DuplicateName("wob")) => true
      _ => false
    }
    assert_true(is_refused, msg=sound)
  }
}

///|
test "a sound and a recorded sample cannot have the same name" {
  let recorded = @palette.Catalog::standard().add_sample("beep", root="60")
  let refuses = (draft : @mini.Draft) => {
    guard draft.state().diagnostic() is Some({ problem: Mistake(at, why), .. }) else {
      fail("both are there")
    }
    assert_true(draft.state().text()[at:].has_prefix("beep"))
    assert_true(why.contains("beep"))
  }
  refuses(@mini.Draft(beep + tune, catalog=recorded, heading~))
  let draft = @mini.Draft(beep + tune, heading~)
  let before = identities(draft)
  ignore(draft.extend_catalog(recorded).unwrap())
  refuses(draft)
  assert_eq(draft.catalog().samples().length(), recorded.samples().length())
  ignore(change(draft, "sound beep", "sound boop"))
  ignore(change(draft, "s(\"beep\")", "s(\"boop\")"))
  assert_true(draft.state().diagnostic() is None)
  assert_true(words_of(draft, before).contains("a4"))
}

///|
test "what is written above a score is in its vocabulary" {
  let samples = @palette.Catalog::standard()
  let { catalog, .. } = heading(echo + beep, samples)
  let vocabulary = @mini.vocabulary(catalog~)
  guard vocabulary.sounds.iter().find_first(sound => sound.name == "beep")
    is Some({ source: Written, .. }) else {
    fail("no beep")
  }
  assert_true(vocabulary.sounds.iter().all(sound => sound.name != "echo"))
  for name in ["open", "echo"] {
    let calls = vocabulary.calls.filter(call => call.name == name)
    guard calls is [{ position: AfterPattern, .. }, { position: Callback, .. }] else {
      fail("\{name}: \{calls.length()}")
    }
    assert_eq(calls[0].required.length(), 1)
    assert_eq(calls[0].optional.length(), if name == "echo" { 1 } else { 0 })
    let methods = @mini.methods_after("note(\"c4\").s(\"beep\")", catalog~)
    assert_true(methods.any(call => call.name == name))
    assert_false(@mini.vocabulary().calls.any(call => call.name == name))
  }
}

///|
test "a score over a limit is told by its lines in the whole text" {
  let score = "let g = s(\"hh*64\").ply(12).fast(4).fast(8);\n$: g\n$: s(\"bd*4\")"
  let told = (text : String) => {
    let draft = @mini.Draft(text, heading~)
    let window = @pattern.QueryWindow::from_span(@time.Rational(1L, 4L)).unwrap()
    guard draft.check_playback_within(window) is Err({ problem, .. }) else {
      fail("not over a limit")
    }
    guard problem.at() is Some(at) else { fail("no place") }
    (at, problem.message())
  }
  let (at, message) = told(score)
  let above = "// one\n" + beep.trim_end().to_owned() + "\n"
  let (at_below, message_below) = told(above + score)
  assert_eq(at_below, above.length() + at)
  assert_true(message.contains("g (line 1)"))
  assert_eq(
    message_below,
    message
    .replace(old="g (line 1)", new="g (line 5)")
    .replace(old="\"bd*4\") (line 3)", new="\"bd*4\") (line 7)"),
  )
}

///|
test "a wrong number in a sound that nothing uses is a mistake, until it is put right" {
  let unused = "sound dull(signal) { output 0.5 * signal * decay(1); }\n"
  let draft = @mini.Draft(unused + beep + tune, heading~)
  let before = identities(draft)
  let broken = change(draft, "decay(1)", "decay(9999)")
  guard broken.diagnostic() is Some({ problem: Mistake(at, why), .. }) else {
    fail("no mistake")
  }
  assert_true(broken.text()[at:].has_prefix("9999"))
  assert_true(why.contains("'decay'"))
  assert_true(draft.playback_input() is Err(_))
  assert_true(change(draft, "decay(9999)", "decay(1)").diagnostic() is None)
  assert_eq(identities(draft), before)
}

///|
test "a text that is too long is refused before its sounds are read" {
  // Its first character is a mistake in a sound.
  let text = "sound (" + "x".repeat(262144)
  try
    @text.read(text, @presets.standard(), @palette.Catalog::standard())
  catch {
    OverLimit(Song(Budget({ budget: TextLength, .. }))) => ()
    problem => fail(problem.message())
  } noraise {
    _ => fail("read")
  }
}
