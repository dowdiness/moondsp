///|
test "named groups preserve cycles and transformations without mutating definitions" {
  let source =
    #|let motif = note("E4 G4 A4").slow(3);
    #|let beat = s("bd");
    #|let groove = stack(motif, beat);
    #|stack(groove.gain(0.2), motif)
  let inline = "stack(stack(note(\"E4 G4 A4\").slow(3),s(\"bd\")).gain(0.2),note(\"E4 G4 A4\").slow(3))"
  assert_named_compiles_like(source, inline, song_span(0L, 1L, 12L, 1L))
}

///|
test "definitions work with dollar stack lines" {
  let source = "let tone = note(\"60\");\n$: tone\n$: tone.gain(0.2)"
  let inline = "stack(note(\"60\"),note(\"60\").gain(0.2))"
  assert_named_compiles_like(source, inline, song_span(0L, 1L, 1L, 1L))
}

///|
test "definitions are scoped to one input" {
  let source = "let tone = note(\"60\"); tone"
  for
    parse in [
      fn(input) { Ok(ignore(@mini.parse(input))) catch { e => Err(e) } },
      fn(input) { Ok(ignore(@mini.parse_doc(input))) catch { e => Err(e) } },
    ] {
    assert_true(parse(source) is Ok(_))
    assert_true(parse("tone") is Err(_))
  }
}

///|
test "binding diagnostics reject duplicates unresolved names and recursive definitions" {
  let cases = [
    ("let a = note(\"60\"); let a = note(\"62\"); a", "duplicate pattern 'a'"),
    ("let a = missing; a", "undefined pattern 'missing'"),
    ("let a = a; a", "undefined pattern 'a'"),
    ("let a = b; let b = a; a", "undefined pattern 'b'"),
    ("let s = note(\"60\"); s", "reserved pattern name 's'"),
    // Every call name is reserved, including silence and bpm.
    ("let silence = note(\"60\"); silence", "reserved pattern name 'silence'"),
    ("let bpm = note(\"60\"); bpm", "reserved pattern name 'bpm'"),
    ("let a = note(\"60\") a", "expected ';'"),
  ]
  for (source, message) in cases {
    for
      result in [
        Ok(ignore(@mini.parse(source))) catch {
          e => Err(e)
        },
        Ok(ignore(@mini.parse_song(source))) catch {
          e => Err(e)
        },
        Ok(ignore(@mini.parse_doc(source))) catch {
          e => Err(e)
        },
      ] {
      match result {
        Err(problem) => assert_true(problem.to_string().contains(message))
        Ok(_) => fail("expected binding error: \{source}")
      }
    }
  }
}

///|
test "one definition edit changes every section while preserving song layout" {
  let suffix = "song(section(\"a\",3,theme),section(\"b\",4,theme),part(\"a1\",\"a\"),part(\"b1\",\"b\"))"
  let before = @mini.parse_song("let theme = note(\"60\").slow(3); " + suffix).song()
  let after = @mini.parse_song("let theme = note(\"72\").slow(3); " + suffix).song()
  @debug.assert_eq(before.duration(), after.duration())
  let span = song_span(0L, 1L, 7L, 1L)
  let old_events = song_events(before, span)
  let events = song_events(after, span)
  @debug.assert_eq(events.length(), old_events.length())
  for i in 0..<events.length() {
    @debug.assert_eq(events[i].whole, old_events[i].whole)
    @debug.assert_eq(events[i].part, old_events[i].part)
    @debug.assert_eq(pitch_of(old_events[i].value), Some(60.0))
    @debug.assert_eq(pitch_of(events[i].value), Some(72.0))
  }
}

///|
fn assert_named_events(
  actual : Array[@pattern.Event[@score.ScoreEvent]],
  expected : Array[@pattern.Event[@score.ScoreEvent]],
) -> Unit raise {
  // Compare the complete audible event, without depending on source identities.
  @debug.assert_eq(
    actual.map(event => {
      (event.whole, event.part, event.value.controls.entries())
    }),
    expected.map(event => {
      (event.whole, event.part, event.value.controls.entries())
    }),
  )
}

///|
fn assert_named_compiles_like(
  source : String,
  inline : String,
  span : @pattern.TimeSpan,
) -> Unit raise {
  assert_named_events(
    @mini.parse(source).query(span),
    @mini.parse(inline).query(span),
  )
}

///|
test "Draft definition edits update nested named groups without stale playback" {
  let tail = "let group = stack(tone,tone.gain(0.2)); group.slow(3)"
  let prefix = "let tone = note(\""
  let draft = @mini.Draft(prefix + "60\"); " + tail)
  let span = song_span(0L, 1L, 3L, 1L)
  for note in [60, 72, 67] {
    edit_draft(draft, prefix.length(), prefix.length() + 2, note.to_string())
    let snapshot = draft_snapshot(draft)
    let inline = "stack(note(\"\{note}\"),note(\"\{note}\").gain(0.2)).slow(3)"
    assert_named_events(
      snapshot.query(span).map(event => event.event()),
      @mini.parse(inline).query(span),
    )
  }
}

///|
test "named document events retain distinct references and their shared definition source" {
  let doc = @mini.parse_doc(
    "let phrase = note(\"60\").slow(3); stack(phrase,phrase)",
  )
  let snapshot = doc.lower()
  let events = snapshot.query(song_span(0L, 1L, 3L, 1L))
  @debug.assert_eq(events.length(), 2)
  let first = events[0].pattern_nodes()
  let second = events[1].pattern_nodes()
  assert_true(first[1] != second[1])
  @debug.assert_eq(first[first.length() - 1], second[second.length() - 1])
  guard doc.referenced_definition(first[1]) is Some(definition) else {
    fail("reference became opaque")
  }
  assert_true(definition.contains_node(first[first.length() - 1]))
}

///|
fn[T] assert_undefined_pattern_at(
  result : Result[T, @mini.SourceProblem],
  name : String,
  position : Int32,
) -> Unit raise {
  guard result is Err(problem) else { fail("expected an undefined pattern") }
  let error = problem.to_string()
  assert_true(error.contains("undefined pattern '\{name}'"))
  assert_true(error.has_prefix("position \{position}:"))
}

///|
test "notation mistakes and undefined names are reported in source order" {
  let invalid_note_first = "stack(note(\"NotANote\"), missing)"
  let undefined_name_first = "stack(missing, note(\"NotANote\"))"
  for
    parsed in [
      Ok(ignore(@mini.parse(invalid_note_first))) catch {
        e => Err(e)
      },
      Ok(ignore(@mini.parse_doc(invalid_note_first))) catch {
        e => Err(e)
      },
    ] {
    assert_eq(parsed, Err(Mistake(12, "expected note name or number")))
  }
  // Control values are read in the same pass as the notation before them.
  let control_after_note = "note(\"c4 x\").gain(\"0.5 y\")"
  assert_eq(
    Ok(ignore(@mini.parse(control_after_note))) catch {
      e => Err(e)
    },
    Err(Mistake(9, "expected note name or number")),
  )
  assert_undefined_pattern_at(
    Ok(@mini.parse(undefined_name_first)) catch {
      e => Err(e)
    },
    "missing",
    6,
  )
  assert_undefined_pattern_at(
    Ok(@mini.parse_doc(undefined_name_first)) catch {
      e => Err(e)
    },
    "missing",
    6,
  )
}

///|
test "undefined names are reported before missing declaration terminators" {
  let prefix = "let a = "
  let source = prefix + "missing note(\"60\")"
  assert_undefined_pattern_at(
    Ok(@mini.parse(source)) catch {
      e => Err(e)
    },
    "missing",
    prefix.length(),
  )
  assert_undefined_pattern_at(
    Ok(@mini.parse_doc(source)) catch {
      e => Err(e)
    },
    "missing",
    prefix.length(),
  )
  assert_undefined_pattern_at(
    Ok(@mini.parse_song(source)) catch {
      e => Err(e)
    },
    "missing",
    prefix.length(),
  )
}

///|
test "unused definitions are validated" {
  let source = "let unused = note(\"NotANote\"); note(\"60\")"
  assert_true((Ok(@mini.parse(source)) catch { e => Err(e) }) is Err(_))
}

///|
fn exponential_let_dag_bindings(
  steps : Int32,
  base : String,
) -> (String, String) {
  let sb = StringBuilder()
  sb <+ "let d0 = \{base}; "
  for i in 1..<=steps {
    sb <+ "let d\{i} = d\{i - 1} + d\{i - 1}; "
  }
  (sb.to_string(), "d\{steps}")
}

///|
test "exponential let DAG is rejected before lowering in parse, parse_snapshot, parse_song, and PlaybackInput::lower" {
  // 25-step and 30-step DAGs (including zero-event silence DAGs) must fail fast
  // with the expansion limit instead of exploding to 2^N entries during lowering.
  for steps in [25, 30] {
    for base in ["s(\"bd\")", "silence()"] {
      let (defs, root) = exponential_let_dag_bindings(steps, base)
      let pattern_source = "\{defs}\{root}"
      let song_source = "\{defs}song(section(\"sec\", 1, \{root}), part(\"p\", \"sec\"))"

      assert_true(
        (Ok(@mini.parse(pattern_source)) catch { e => Err(e) })
        is Err(OverLimit(PatternExpansion(_))),
      )
      assert_true(
        (Ok(@mini.parse_snapshot(pattern_source)) catch { e => Err(e) })
        is Err(OverLimit(PatternExpansion(_))),
      )
      assert_true(
        (Ok(@mini.parse_song(song_source)) catch { e => Err(e) })
        is Err(OverLimit(PatternExpansion(_))),
      )

      let pattern_input = @mini.PlaybackInput::text(pattern_source)
      let pattern_problem : @mini.SourceProblem? = try
        pattern_input.lower()
      catch {
        problem => Some(problem)
      } noraise {
        _ => None
      }
      assert_true(pattern_problem is Some(OverLimit(PatternExpansion(_))))

      let song_input = @mini.PlaybackInput::text(song_source)
      let song_problem : @mini.SourceProblem? = try song_input.lower() catch {
        problem => Some(problem)
      } noraise {
        _ => None
      }
      assert_true(song_problem is Some(OverLimit(PatternExpansion(_))))
    }
  }

  // A small legitimate let DAG remains accepted.
  let (small_defs, small_root) = exponential_let_dag_bindings(3, "s(\"bd\")")
  let small_pat = "\{small_defs}\{small_root}"
  let small_song = "\{small_defs}song(section(\"sec\", 1, \{small_root}), part(\"p\", \"sec\"))"
  ignore(@mini.parse(small_pat))
  ignore(@mini.parse_snapshot(small_pat))
  ignore(@mini.parse_song(small_song))
}

///|
test "Draft::signal_graphs rejects exponential let DAGs without lowering" {
  // 25-step DAGs with and without signals (for both patterns and songs) must
  // never expand beyond the lowering budget. A source without signals
  // can bypass lowering entirely.
  for base in ["note(\"C2\").lpf(sine.range(200, 1200))", "s(\"bd\")"] {
    let (defs, root) = exponential_let_dag_bindings(25, base)
    let pattern_source = "\{defs}\{root}"
    let song_source = "\{defs}song(section(\"sec\", 1, \{root}), part(\"p\", \"sec\"))"

    for source in [pattern_source, song_source] {
      let draft = @mini.Draft(source)
      let result = Ok(draft.signal_graphs(buckets=16)) catch { e => Err(e) }
      if base.contains("sine") {
        assert_true(result is Err(Source(OverLimit(_))))
      } else {
        assert_true(result is Ok([]))
      }
    }
  }

  // A small legitimate let DAG with a signal still produces its signal graph.
  let (small_defs, small_root) = exponential_let_dag_bindings(
    3, "note(\"C2\").lpf(sine.range(200, 1200))",
  )
  let small_pattern_draft = @mini.Draft("\{small_defs}\{small_root}")
  assert_true(small_pattern_draft.signal_graphs(buckets=16).length() > 0)
  let small_song_draft = @mini.Draft(
    "\{small_defs}song(section(\"sec\", 1, \{small_root}), part(\"p\", \"sec\"))",
  )
  assert_true(small_song_draft.signal_graphs(buckets=16).length() > 0)
}
