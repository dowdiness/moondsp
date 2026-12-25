///|
fn overlay_event_signatures(
  events : Array[@score.EvaluatedEvent],
) -> Array[(@time.Span, @time.Span, Map[@control.Control, Double])] {
  events.map(event => (event.whole, event.part, event.value.controls.entries()))
}

///|
fn snapshot_event_signatures(
  events : Array[@pattern.Event[@score.ScoreEvent]],
) -> Array[(@time.Span, @time.Span, Map[@control.Control, Double])] {
  events.map(event => {
    (event.whole.unwrap(), event.part, event.value.controls.entries())
  })
}

///|
test "plus matches explicit stack including event times and controls" {
  let plus = @mini.parse("s(\"bd\").gain(0.25) + s(\"sd\").pan(-0.5)")
  let explicit = @mini.parse("stack(s(\"bd\").gain(0.25), s(\"sd\").pan(-0.5))")
  @debug.assert_eq(
    overlay_event_signatures(plus.events()),
    overlay_event_signatures(explicit.events()),
  )
}

///|
test "method chains bind more tightly than overlay unless grouped" {
  let grouped = @mini.parse("(s(\"bd\") + s(\"sd\")).fast(2)")
  let explicit = @mini.parse("stack(s(\"bd\"), s(\"sd\")).fast(2)")
  @debug.assert_eq(
    overlay_event_signatures(grouped.events()),
    overlay_event_signatures(explicit.events()),
  )
  let ungrouped = @mini.parse("s(\"bd\") + s(\"sd\").fast(2)")
  let right_only = @mini.parse("stack(s(\"bd\"), s(\"sd\").fast(2))")
  @debug.assert_eq(
    overlay_event_signatures(ungrouped.events()),
    overlay_event_signatures(right_only.events()),
  )
}

///|
test "ordinary whitespace around plus is accepted" {
  let spaced = @mini.parse("s(\"bd\")  +\n  s(\"sd\")")
  let explicit = @mini.parse("stack(s(\"bd\"), s(\"sd\"))")
  @debug.assert_eq(
    overlay_event_signatures(spaced.events()),
    overlay_event_signatures(explicit.events()),
  )
}

///|
test "parentheses keep repeated reference behavior" {
  let references = @mini.parse(
    "let motif = note(\"60\").gain(0.5); (motif) + motif",
  )
  let explicit = @mini.parse(
    "stack(note(\"60\").gain(0.5), note(\"60\").gain(0.5))",
  )
  @debug.assert_eq(
    overlay_event_signatures(references.events()),
    overlay_event_signatures(explicit.events()),
  )
}

///|
test "plus works in dollar stack lines" {
  let dollar = @mini.parse("$: s(\"bd\") + s(\"sd\")")
  let explicit = @mini.parse("stack(s(\"bd\"), s(\"sd\"))")
  @debug.assert_eq(
    overlay_event_signatures(dollar.events()),
    overlay_event_signatures(explicit.events()),
  )
}

///|
test "plus works in song sections" {
  let song = @mini.parse_song(
    "song(section(\"a\",1,s(\"bd\") + s(\"sd\")),part(\"a1\",\"a\"))",
  )
  let actual = song_events(song, song_span(0L, 1L, 1L, 1L))
  let explicit = @mini.parse("stack(s(\"bd\"), s(\"sd\"))")
  @debug.assert_eq(
    overlay_event_signatures(actual),
    overlay_event_signatures(explicit.events()),
  )
}

///|
fn overlay_draft_snapshot(
  source : String,
) -> @pattern.PatternSnapshot[@score.ScoreEvent, @pattern.EventOrigin] raise {
  let input = match @mini.Draft(source).prepare_playback() {
    Ok(input) => input
    Err(diagnostic) => fail(diagnostic.problem().to_string())
  }
  guard input.lower() is Pattern(snapshot) else {
    fail("expected tracked pattern")
  }
  snapshot
}

///|
test "parentheses preserve document events and source paths" {
  let arc = song_span(0L, 1L, 1L, 1L)
  let actual = overlay_draft_snapshot(
    "s(\"bd\").gain(0.25) + (s(\"sd\").pan(-0.5))",
  )
  let expected = overlay_draft_snapshot(
    "stack(s(\"bd\").gain(0.25), s(\"sd\").pan(-0.5))",
  )
  @debug.assert_eq(
    snapshot_event_signatures(actual.pat().query(arc)),
    snapshot_event_signatures(expected.pat().query(arc)),
  )
  @debug.assert_eq(
    actual.query(arc).map(event => event.pattern_nodes()),
    expected.query(arc).map(event => event.pattern_nodes()),
  )
}

///|
test "overlay rejects missing operands, unmatched groups, and same-line trailing layers" {
  for
    source in [
      "+", "s(\"bd\") +", "s(\"bd\") ++ s(\"sd\")", "s(\"bd\") + + s(\"sd\")", "(s(\"bd\") + s(\"sd\")",
      "s(\"bd\") + 2", "s(\"bd\") s(\"sd\")", "s(\"bd\") /* same line */ s(\"sd\")",
      "$:", "$:\n$: s(\"bd\")", "s(\"bd\")\n$:", "s(\"bd\")\nlet x = s(\"sd\");\nx",
      "s(\"bd\")\nbpm(120);", "s(\"bd\")\n/* unterminated", "s(\"bd\ns(\"sd\")",
    ] {
    assert_true((Ok(@mini.parse(source)) catch { e => Err(e) }) is Err(_))
  }
}

///|
test "plus inside quoted chord notation remains chord content" {
  let pat = @mini.parse("chord(\"C+7\")")
  let events = pat.events()
  @debug.assert_eq(events.map(event => pitch_of(event.value)), [
    60.0, 64.0, 68.0, 70.0,
  ])
}

///|
test "editing a binding keeps the playback identity of its use site" {
  let before = overlay_draft_snapshot("let motif = note(\"60\").slow(3); motif")
  let after = overlay_draft_snapshot("let motif = note(\"72\").slow(4); motif")
  @debug.assert_eq(
    before.pat().entries()[0].entry_key(),
    after.pat().entries()[0].entry_key(),
  )
  @debug.assert_eq(
    after
    .pat()
    .query(song_span(0L, 1L, 1L, 1L))
    .map(event => pitch_of(event.value)),
    [72.0],
  )
}

///|
test "regrouping a shaped document preserves known material content and addresses" {
  let before = overlay_draft_snapshot(
    "(stack(note(\"60\"), note(\"72\")) + note(\"84\")).gain(0.3).slow(3).rev()",
  )
  let after = overlay_draft_snapshot(
    "(note(\"60\") + (note(\"72\") + note(\"84\"))).gain(0.3).slow(3).rev()",
  )
  assert_true(before.pat().material().same_content(after.pat().material()))
  let old_entries = before.pat().entries()
  let new_entries = after.pat().entries()
  for index in 0..<old_entries.length() {
    @debug.assert_eq(
      before.pat().entries()[index].entry_key(),
      after.pat().entries()[index].entry_key(),
    )
    assert_true(old_entries[index].same_content(new_entries[index]))
  }
}

///|
test "implicit newline overlay matches dollar stack, plus, and explicit stack" {
  let arc = song_span(0L, 1L, 1L, 1L)
  let expected = overlay_draft_snapshot("stack(s(\"bd\"), s(\"sd\"))")
  for
    source in [
      "s(\"bd\")\ns(\"sd\")", "$: s(\"bd\")\n$: s(\"sd\")", "s(\"bd\") + s(\"sd\")",
    ] {
    let actual = overlay_draft_snapshot(source)
    @debug.assert_eq(
      snapshot_event_signatures(actual.pat().query(arc)),
      snapshot_event_signatures(expected.pat().query(arc)),
    )
    @debug.assert_eq(
      actual.query(arc).map(event => event.pattern_nodes()),
      expected.query(arc).map(event => event.pattern_nodes()),
    )
  }
}

///|
test "implicit newline overlay preserves multiline chains, multiline plus, comments, and blank lines" {
  let source =
    #|// drums
    #|s("bd")
    #|  .fast(2)
    #|
    #|/* bass + hats */
    #|note("60")
    #|  + s("hh")
    #|
    #|// mixed with $:
    #|$: s("sd")
  let explicit = @mini.parse(
    "stack(s(\"bd\").fast(2), note(\"60\") + s(\"hh\"), s(\"sd\"))",
  )
  let actual = @mini.parse(source)
  @debug.assert_eq(
    overlay_event_signatures(actual.events()),
    overlay_event_signatures(explicit.events()),
  )
  let draft = @mini.Draft(source)
  let events = draft_snapshot(draft).query(draft_arc())
  @debug.assert_eq(
    snapshot_event_signatures(events.map(e => e.event())),
    overlay_event_signatures(explicit.events()),
  )
}

///|
test "mixed dollar and bare top-level layers work in both orders" {
  let explicit = @mini.parse("stack(s(\"bd\"), s(\"sd\"))")
  for source in ["$: s(\"bd\")\ns(\"sd\")", "s(\"bd\")\n$: s(\"sd\")"] {
    let actual = @mini.parse(source)
    @debug.assert_eq(
      overlay_event_signatures(actual.events()),
      overlay_event_signatures(explicit.events()),
    )
    let draft = @mini.Draft(source)
    let events = draft_snapshot(draft).query(draft_arc())
    @debug.assert_eq(
      snapshot_event_signatures(events.map(e => e.event())),
      overlay_event_signatures(explicit.events()),
    )
  }
}

///|
test "let and bpm declarations compose with implicit newline layers" {
  let source =
    #|let beat = s("bd");
    #|bpm(108);
    #|beat
    #|s("hh").fast(2)
  let draft = @mini.Draft(source)
  guard draft.prepare_playback() is Ok(_) else { fail("expected valid draft") }
  let window = @pattern.QueryWindow::from_span(@time.Rational(1L, 16L)).unwrap()
  assert_eq(draft.check_playback_within(window).unwrap().bpm(), 108.0)
  let events = draft_snapshot(draft).query(draft_arc())
  let explicit = @mini.parse("stack(s(\"bd\"), s(\"hh\").fast(2))")
  @debug.assert_eq(
    snapshot_event_signatures(events.map(e => e.event())),
    overlay_event_signatures(explicit.events()),
  )
}

///|
test "multiline song mode is never treated as an implicit pattern stack" {
  let source =
    #|let beat = s("bd");
    #|bpm(104);
    #|song(
    #|  section("a", 1, beat),
    #|  part("a1", "a")
    #|)
  let draft = @mini.Draft(source)
  guard draft.prepare_playback() is Ok(prepared) else {
    fail("expected valid multiline song")
  }
  let window = @pattern.QueryWindow::from_span(@time.Rational(1L, 16L)).unwrap()
  assert_eq(draft.check_playback_within(window).unwrap().bpm(), 104.0)
  guard prepared.lower() is Song(_) else { fail("expected song arrangement") }
  // A trailing pattern line after song(...) must still be rejected.
  let trailing = source + "\ns(\"sd\")"
  assert_true(@mini.Draft(trailing).prepare_playback() is Err(_))
}

///|
test "Draft tracks origins on implicit newline layers and preserves line 2+ across line 1 syntax errors" {
  let draft = @mini.Draft("s(\"bd\")\ns(\"sd\")")
  let before = draft_snapshot(draft).query(draft_arc())
  assert_eq(before.length(), 2)
  assert_true(before[0].origin().atom() != before[1].origin().atom())
  let sd_origin = before[1].origin()
  match draft.locate_origin(sd_origin) {
    @mini.OriginLocation::Located(range, _) => {
      assert_eq(range.start(), 11)
      assert_eq(range.end(), 13)
    }
    _ => fail("expected sd origin on line 2 to be located")
  }
  // Break line 1 with an unclosed quote: `s("bd` + `\ns("sd")`.
  edit_draft(draft, 5, 7, "")
  assert_true(draft.prepare_playback() is Err(_))
  match draft.locate_origin(sd_origin) {
    @mini.OriginLocation::Located(range, _) => {
      assert_eq(range.start(), 9)
      assert_eq(range.end(), 11)
    }
    _ =>
      fail("expected sd origin on line 2 to survive unclosed quote on line 1")
  }
  // Repair line 1 back to `s("bd")` and verify sd kept the exact same identity.
  edit_draft(draft, 5, 5, "\")")
  let repaired = draft_snapshot(draft).query(draft_arc())
  assert_eq(repaired[1].origin().atom(), sd_origin.atom())
  // Break line 1 with an incomplete method call: `s("bd").fast(` + `\ns("sd")`.
  edit_draft(draft, 7, 7, ".fast(")
  assert_true(draft.prepare_playback() is Err(_))
  match draft.locate_origin(sd_origin) {
    @mini.OriginLocation::Located(range, _) => {
      assert_eq(range.start(), 17)
      assert_eq(range.end(), 19)
    }
    _ =>
      fail(
        "expected sd origin on line 2 to survive incomplete method call on line 1",
      )
  }
  // Remove the incomplete method call and toggle `$:` on line 1; sd keeps its identity.
  edit_draft(draft, 7, 13, "")
  edit_draft(draft, 0, 0, "$: ")
  let prefixed = draft_snapshot(draft).query(draft_arc())
  assert_eq(prefixed[1].origin().atom(), sd_origin.atom())
}
