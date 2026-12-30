// Which effect of a text is which of the text that it becomes by an edit.

///|
/// The effects of `draft` in the order of the text, each by its call and its number among
/// those of that call.
fn effect_ids(draft : Draft) -> Array[@identity.EffectId] raise {
  guard draft.prepare_playback() is Ok(input) else {
    fail("not a score: \{draft.state().text()}")
  }
  let written = finish_score(input).effects.written.iter().collect()
  written.sort_by((a, b) => (a.at, a.id.nth).compare((b.at, b.id.nth)))
  written.map(effect => effect.id)
}

///|
/// Change the text of `draft` to `text` by one edit of what is different.
fn retype(draft : Draft, text : String) -> Unit raise {
  let old = draft.state().text()
  let shorter = old.length().min(text.length())
  let mut from = 0
  while from < shorter && old[from] == text[from] {
    from += 1
  }
  let mut same = 0
  while same < shorter - from &&
        old[old.length() - 1 - same] == text[text.length() - 1 - same] {
    same += 1
  }
  let edit = TextEdit(
    from~,
    to=old.length() - same,
    inserted=text[from:text.length() - same].to_owned(),
  )
  guard draft.edit(EditTransaction(base=draft.at, edits=[edit])) is Ok(_) else {
    fail("refused: \{text}")
  }
}

///|
/// Which effects of the first text each effect of the last one is, by their numbers in the
/// order of the text. -1 is a new one.
fn kept_through(texts : Array[String]) -> Array[Int32] raise {
  let draft = Draft(texts[0], catalog=with_effects)
  let before = effect_ids(draft)
  for text in texts[1:] {
    retype(draft, text)
  }
  effect_ids(draft).map(id => before.search(id).unwrap_or(-1))
}

///|
test "an effect is the same as long as nobody touches its call" {
  let x = "note(\"60\")"
  let cases = [
    ["\{x}.echo(0.3)", "\{x}.echo(0.3).gain(0.5)"],
    ["\{x}.echo(0.3)", "s(\"bd\").echo(0.3)"],
    ["\{x}.echo(0.3)", "\{x}.crunch(2).echo(0.3)"],
    ["$: \{x}.echo(0.3)", "$: \{x}.echo(0.3)\n$: \{x}.echo(0.3)"],
    ["$: \{x}.echo(0.3)", "$: s(\"bd\").echo(0.3)\n$: \{x}.echo(0.3)"],
    ["\{x}.echo(0.3)", "\{x}.echo(0.2)"],
    ["\{x}.echo(\"0.3 0.2\")", "\{x}.echo(\"0.3 0.1\")"],
    // One call that is used twice, and then three times.
    [
      "let p = \{x}.echo(0.3); stack(p, p)",
      "let p = \{x}.echo(0.3); stack(p, p, p)",
    ],
    ["\{x}.echo(0.3)", "s(\"bd\")", "\{x}.echo(0.3)"],
  ]
  inspect(
    cases
    .map(case => "\{kept_through(case).map(at => at.to_string()).join(" ")}")
    .join(", "),
    content="0, 0, -1 0, 0 -1, -1 0, -1, -1, 0 1 -1, -1",
  )
}

///|
test "a mistake elsewhere in the text ends no identity" {
  let (x, y) = ("note(\"60 62\")", ".echo(0.3).gain(0.5)")
  let cases = [
    // Before it: typed letter by letter, and a quote that is open for a moment.
    [
      x + y,
      "\{x}.\{y}",
      "\{x}.cru\{y}",
      "\{x}.crunch(\{y}",
      "\{x}.crunch(2)\{y}",
    ],
    [x + y, "note(\"60 62)" + y, "note(\"60 64\")" + y],
    // After it, and in the line above.
    [x + y, x + y + ".pa", x + y + ".pan(1)"],
    ["s(\"bd\")\n" + x + y, "s(\"bd\n" + x + y, "s(\"bd hh\")\n" + x + y],
    // In a name that it uses, and in one that uses it.
    [
      "let p = \{x}; p\{y}",
      "let p = note(\"60 62; p\{y}",
      "let p = note(\"60 64\"); p\{y}",
    ],
    // Touched while another mistake hides it.
    [
      x + y,
      "\{x}.\{y}",
      "\{x}..echo(0.2).gain(0.5)",
      "\{x}.echo(0.2).gain(0.5)",
    ],
    [x + y, "\{x}.\{y}", "\{x}..echo(0.2).gain(0.5)", x + y],
  ]
  inspect(
    cases
    .map(case => "\{kept_through(case).map(at => at.to_string()).join(" ")}")
    .join(", "),
    content="-1 0, 0, 0, 0, 0, -1, -1",
  )
}

///|
test "a word that became part of another one does not come back" {
  let draft = Draft("note(\"60\")")
  let first = draft.sources.atoms[0].id
  retype(draft, "note(\"60.5\")")
  retype(draft, "note(\"60\")")
  assert_true(draft.sources.atoms[0].id != first)
  let draft = Draft("note(\"60\").gain(saw)")
  let first = draft.sources.atoms[1].id
  retype(draft, "note(\"60\").gain(isaw)")
  retype(draft, "note(\"60\").gain(saw)")
  assert_true(draft.sources.atoms[1].id != first)
}

///|
test "what sounds is still found in the text behind a mistake, until it is touched" {
  let draft = Draft("note(\"60\").gain(sine)")
  let signal = draft.sources.atoms.iter().find_first(a => a.kind == "signal")
  guard signal is Some({ id, .. }) else { fail("no signal") }
  let found = () => {
    let lookup = draft.wire_lookup()
    lookup
    .locate_signal(id.epoch.serial, id.serial)
    .map(range => draft.state().text()[range.start:range.end].to_owned())
  }
  retype(draft, "note(\"60\").cru.gain(sine)")
  assert_eq(draft.sources.read_atoms().map(a => a.kind).collect(), ["note"])
  assert_eq(found(), Some("sine"))
  retype(draft, "note(\"60\").cru.gain(saw)")
  assert_eq(found(), None)
}

///|
test "what a mistake hides stays as small as the text" {
  let draft = Draft("s(\"bd\")\n", catalog=with_effects)
  for i in 0..<50 {
    // Each time all is hidden behind a mistake, and read again.
    let text = "s(\"bd\")\n.x\{i}"
    retype(draft, text)
    retype(draft, "note(\"6\{i % 10} 62\").echo(0.\{i + 1})")
    retype(draft, "note(\"6\{i % 10} 62).echo(0.\{i + 1})")
    assert_true(draft.sources.atoms.length() <= 4)
  }
}

///|
test "effects are the same while something is begun above the score" {
  let score = "let b = s(\"bd\").echo(0.3); b.gain(0.5)"
  let above = "one--"
  let heading : ReadHeading = (text, catalog) => {
    let end = if text.has_prefix("one") {
      text.find("--").unwrap() + 2
    } else {
      0
    }
    {
      above: text[:end].to_owned(),
      score: " ".repeat(end) + text[end:].to_owned(),
      catalog,
    }
  }
  for text in [score, above + score] {
    let draft = Draft(text, catalog=with_effects, heading~)
    let before = effect_ids(draft)
    let at = text.length() - score.length()
    for i in 1..<=5 {
      retype(draft, text[:at].to_owned() + "sound"[:i].to_owned() + score)
      assert_true(draft.state().diagnostic() is Some(_))
    }
    retype(draft, text)
    assert_eq(effect_ids(draft), before)
  }
}
