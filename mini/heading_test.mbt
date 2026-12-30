///|
/// Stands in for a language above the score: each word above the line `--` is a sound,
/// and `?` is a mistake.
fn heading_with(
  read_texts : Array[String],
) -> (String, @palette.Catalog) -> @mini.Heading raise @mini.SourceProblem {
  (text, given) => {
    read_texts.push(text)
    guard text.find("--\n") is Some(end) else {
      { above: "", score: text, catalog: given, }
    }
    if text.find("?") is Some(at) && at < end {
      raise Mistake(at, "what?")
    }
    let mut catalog = given
    for name in text[:end].split(" ").filter(word => !word.is_empty()) {
      catalog = catalog.add_sample(name, root=@pitch.RootPitch(60.0)) catch {
        _ => raise Mistake(0, "no name: \{name}")
      }
    }
    let above = text[:end + 3].to_owned()
    { above, score: " ".repeat(end + 3) + text[end + 3:].to_owned(), catalog, }
  }
}

///|
fn draft_with_heading(text : String) -> @mini.Draft raise {
  @mini.Draft(text, heading=heading_with([]))
}

///|
test "a score names what stands above it, also when it is frozen" {
  let draft = draft_with_heading("zing zong --\ns(\"zing\")")
  assert_eq(draft.above(), "zing zong --\n")
  // Those are not names that were given.
  assert_true(draft.catalog().find("zing") is None)
  guard draft.prepare_playback() is Ok(input) else { fail("no score") }
  let events = query_program(input.compile_program(), draft_arc())
  assert_eq(events.length(), 1)
  assert_true(locate_event(draft, events[0]) is Located({ start: 16, .. }, _))
  // Names that come from elsewhere are given to what reads them.
  let more = draft.catalog().add_sample("rain", root=@pitch.RootPitch(60.0))
  edit_draft(draft, 16, 20, "zing rain")
  assert_true(draft.state().diagnostic() is Some(_))
  assert_true(draft.extend_catalog(more).unwrap().diagnostic() is None)
  assert_eq(draft.above(), "zing zong --\n")
}

///|
test "a replaced text has nothing of the heading before it" {
  let score = "s(\"zing\")"
  for text in [score, "zing? --\n" + score] {
    let draft = draft_with_heading("zing --\n" + score)
    assert_true(draft.state().diagnostic() is None)
    assert_true(draft.reset(text) is Ok(_))
    assert_eq(draft.above(), "")
    assert_true(draft.state().diagnostic() is Some(_))
    // The heading is read in it like before.
    assert_true(draft.reset("zing --\n" + score).unwrap().diagnostic() is None)
  }
}

///|
test "a text that is too long is refused with its length, and not read" {
  let read_texts = []
  let above = "zing --\n"
  let draft = @mini.Draft(
    above + "s(\"zing\")",
    heading=heading_with(read_texts),
  )
  assert_eq(read_texts.length(), 1)
  // One of the signs of two units is where the heading ended.
  for long in ["🎹".repeat(4097), "x" + "🎹".repeat(4096)] {
    let end = draft.state().text().length()
    edit_draft(draft, 0, end, long)
    guard draft.state().diagnostic()
      is Some(
        {
          problem: OverLimit(
            Budget({ budget: TextLength, usage: Measured(spent), .. }),
          ),
          ..
        },
      ) else {
      fail("not refused")
    }
    assert_eq(spent, long.length().to_double())
  }
  assert_eq(read_texts.length(), 1)
  assert_eq(draft.above(), above)
}

///|
test "a draft that begins with a mistake above its score goes on in the same epoch" {
  let draft = draft_with_heading("zing? --\ns(\"zing\")")
  assert_true(draft.prepare_playback() is Err(_))
  edit_draft(draft, 4, 5, "")
  guard draft.prepare_playback() is Ok(input) &&
    @json.parse(input.encode_wire())
    is {
      "draft": {
        "version": [first, ..],
        "sourceMap": { "epoch": epoch, .. },
        ..
      },
      ..
    } else {
    fail("no score")
  }
  assert_eq(epoch, first)
}

///|
test "panic a score that is not as long as the text has other places" {
  ignore(
    @mini.Draft("s(\"bd\")", heading=(text, catalog) => {
      above: "",
      score: text + " ",
      catalog,
    }),
  )
}
