// A text that is edited with sounds above its score.

///|
let bank : @sound_bank.Sounds = @sounds.standard()

///|
fn heading(
  text : String,
  samples : @sound.Catalog,
) -> @mini.Heading raise @mini.SourceProblem {
  let sounds = @sound_bank.with_samples_of(bank, samples)
  let { sounds, score_at, .. } = @instrument.read(text, sounds) catch {
    Mistake(at, why) => raise Mistake(at, why)
  }
  { score_at, catalog: sounds.catalog(), }
}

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
/// Everything that has an identity in a text that plays.
fn identities(draft : @mini.Draft) -> Json raise {
  guard draft.prepare_playback() is Ok(input) &&
    @json.parse(input.encode_wire())
    is { "draft": { "sourceMap": sources, .. }, .. } else {
    fail("it does not play: \{draft.state().text()}")
  }
  sources
}

///|
/// The words of the text at the places of the atoms in `sources`.
fn words_of(draft : @mini.Draft, sources : Json) -> Array[String] raise {
  guard sources is { "epoch": Number(epoch, ..), "atoms": Array(atoms), .. } else {
    fail("no atoms")
  }
  let lookup = draft.wire_lookup()
  atoms.map(row => {
    guard row is [Number(serial, ..), ..] else { fail("no atom") }
    match lookup.locate_origin(epoch.to_int64(), serial.to_int64(), []) {
      Located(place, _) =>
        draft.state().text()[place.start:place.end].to_owned()
      Unavailable(_) => "lost"
    }
  })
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
test "a sound that is written above a score letter by letter keeps its notes" {
  let draft = @mini.Draft("note(\"a4 e5\").gain(sine)", heading~)
  let before = identities(draft)
  let words = words_of(draft, before)
  for i, unit in beep.code_units() {
    let edit = @mini.TextEdit(from=i, to=i, inserted=beep[i:i + 1].to_owned())
    ignore(unit)
    let base = draft.state().version()
    ignore(draft.edit(@mini.EditTransaction(base~, edits=[edit])).unwrap())
    assert_eq(words_of(draft, before), words)
  }
  assert_eq(words_of(draft, identities(draft)), words)
  assert_eq(draft.above(), beep)
  ignore(change(draft, beep, ""))
  assert_eq(words_of(draft, before), words)
  assert_eq(draft.above(), "")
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
test "a sound and a recorded sample cannot have the same name" {
  let recorded = @sound.Catalog::standard().add_sample(
    "beep",
    root=@moondsp.RootPitch(60.0),
  )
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
  let echo = "sound echo(signal, time, level = 0.6) { output signal + level * self.ago(time); }"
  let samples = @sound.Catalog::standard()
  let { catalog, .. } = heading(beep + echo, samples)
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
