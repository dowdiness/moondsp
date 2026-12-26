///|
fn overlay_event_signatures(
  events : Array[@score.EvaluatedEvent],
) -> Array[(@time.Span, @time.Span, Map[@control.Control, Double])] {
  events.map(event => (event.whole, event.part, event.value.controls.entries()))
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
fn overlay_draft_program(source : String) -> @score.ScoreProgram raise {
  draft_program(@mini.Draft(source))
}

///|
test "parentheses preserve document events and source paths" {
  let arc = song_span(0L, 1L, 1L, 1L)
  let actual = overlay_draft_program(
    "s(\"bd\").gain(0.25) + (s(\"sd\").pan(-0.5))",
  )
  let expected = overlay_draft_program(
    "stack(s(\"bd\").gain(0.25), s(\"sd\").pan(-0.5))",
  )
  @debug.assert_eq(
    overlay_event_signatures(query_program(actual, arc)),
    overlay_event_signatures(query_program(expected, arc)),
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
test "editing a binding updates playback output" {
  let after = overlay_draft_program("let motif = note(\"72\").slow(4); motif")
  @debug.assert_eq(
    query_program(after, song_span(0L, 1L, 1L, 1L)).map(event => {
      pitch_of(event.value)
    }),
    [72.0],
  )
}

///|
test "regrouping a shaped document preserves playback events" {
  let arc = song_span(0L, 1L, 3L, 1L)
  let before = overlay_draft_program(
    "(stack(note(\"60\"), note(\"72\")) + note(\"84\")).gain(0.3).slow(3).rev()",
  )
  let after = overlay_draft_program(
    "(note(\"60\") + (note(\"72\") + note(\"84\"))).gain(0.3).slow(3).rev()",
  )
  @debug.assert_eq(
    overlay_event_signatures(query_program(before, arc)),
    overlay_event_signatures(query_program(after, arc)),
  )
}

///|
test "implicit newline overlay matches dollar stack, plus, and explicit stack" {
  let arc = song_span(0L, 1L, 1L, 1L)
  let expected = overlay_draft_program("stack(s(\"bd\"), s(\"sd\"))")
  for
    source in [
      "s(\"bd\")\ns(\"sd\")", "$: s(\"bd\")\n$: s(\"sd\")", "s(\"bd\") + s(\"sd\")",
    ] {
    let actual = overlay_draft_program(source)
    @debug.assert_eq(
      overlay_event_signatures(query_program(actual, arc)),
      overlay_event_signatures(query_program(expected, arc)),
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
  let events = draft_events(draft)
  @debug.assert_eq(
    overlay_event_signatures(events),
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
    let events = draft_events(draft)
    @debug.assert_eq(
      overlay_event_signatures(events),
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
  assert_eq(draft.check_playback_within(window).unwrap().info.bpm(), 108.0)
  let events = draft_events(draft)
  let explicit = @mini.parse("stack(s(\"bd\"), s(\"hh\").fast(2))")
  @debug.assert_eq(
    overlay_event_signatures(events),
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
  assert_eq(draft.check_playback_within(window).unwrap().info.bpm(), 104.0)
  ignore(prepared.compile_program())
  // A trailing pattern line after song(...) must still be rejected.
  let trailing = source + "\ns(\"sd\")"
  assert_true(@mini.Draft(trailing).prepare_playback() is Err(_))
}

///|
test "Draft tracks origins on implicit newline layers and preserves line 2+ across line 1 syntax errors" {
  let draft = @mini.Draft("s(\"bd\")\ns(\"sd\")")
  let before = draft_events(draft)
  assert_eq(before.length(), 2)
  assert_true(before[0].atom.unwrap() != before[1].atom.unwrap())
  let sd_origin = TestOrigin::from_event(before[1])
  match sd_origin.locate_in(draft) {
    @mini.OriginLocation::Located(range, _) => {
      assert_eq(range.start(), 11)
      assert_eq(range.end(), 13)
    }
    _ => fail("expected sd origin on line 2 to be located")
  }
  // Break line 1 with an unclosed quote: `s("bd` + `\ns("sd")`.
  edit_draft(draft, 5, 7, "")
  assert_true(draft.prepare_playback() is Err(_))
  match sd_origin.locate_in(draft) {
    @mini.OriginLocation::Located(range, _) => {
      assert_eq(range.start(), 9)
      assert_eq(range.end(), 11)
    }
    _ =>
      fail("expected sd origin on line 2 to survive unclosed quote on line 1")
  }
  // Repair line 1 back to `s("bd")` and verify sd kept the exact same identity.
  edit_draft(draft, 5, 5, "\")")
  let repaired = draft_events(draft)
  assert_eq(repaired[1].atom.unwrap(), sd_origin.atom())
  // Break line 1 with an incomplete method call: `s("bd").fast(` + `\ns("sd")`.
  edit_draft(draft, 7, 7, ".fast(")
  assert_true(draft.prepare_playback() is Err(_))
  match sd_origin.locate_in(draft) {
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
  let prefixed = draft_events(draft)
  assert_eq(prefixed[1].atom.unwrap(), sd_origin.atom())
}
