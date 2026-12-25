///|
fn wire_test_input(text : String) -> @mini.PlaybackInput raise {
  let draft = @mini.Draft(text)
  match draft.prepare_playback() {
    Ok(input) => input
    Err(diagnostic) => fail(diagnostic.problem().to_string())
  }
}

///|
fn wire_test_program(input : @mini.PlaybackInput) -> @score.ScoreProgram raise {
  input.compile_program()
}

///|
test "wire roundtrip preserves named routes and frozen source identity" {
  let draft = @mini.Draft("let tone = note(\"60\"); stack(tone, tone)")
  guard draft.prepare_playback() is Ok(input) else { fail("expected input") }
  let encoded = input.encode_wire()
  let before = wire_test_program(input)
  guard draft.edit(
      @mini.EditTransaction::EditTransaction(base=draft.state().version(), edits=[
        @mini.TextEdit::TextEdit(from=0, to=0, inserted=" "),
      ]),
    )
    is Ok(_) else {
    fail("expected edit")
  }
  guard @mini.PlaybackInput::decode_wire(encoded) is Ok(decoded) else {
    fail("decode failed")
  }
  assert_eq(decoded.encode_wire(), input.encode_wire())
  let arc = @time.Span(@time.Rational::from_int(0), @time.Rational::from_int(1))
  let expected = query_program(before, arc)
  let actual = query_program(wire_test_program(decoded), arc)
  guard actual is [left, right] && expected is [expected_left, expected_right] else {
    fail("expected two notes")
  }
  assert_eq(TestOrigin::from_event(left), TestOrigin::from_event(expected_left))
  assert_eq(
    TestOrigin::from_event(right),
    TestOrigin::from_event(expected_right),
  )
  assert_true(
    TestOrigin::from_event(left).bindings()[0].reference() !=
    TestOrigin::from_event(right).bindings()[0].reference(),
  )
  assert_true(locate_event(draft, left) is Located(_, _))
  assert_eq(pitch_of(left.value), 60.0)
}

///|
test "wire rejects forged or missing facts including unused definitions" {
  let input = wire_test_input(
    "let unused = note(\"62\"); let tone = note(\"60\"); tone",
  )
  for corruption in 0..<5 {
    let json = @json.parse(input.encode_wire())
    guard json is Object(fields) &&
      fields.get("draft") is Some(Object(draft)) &&
      draft.get("sourceMap") is Some(Object(sources)) &&
      sources.get("atoms") is Some(Array(atoms)) &&
      sources.get("references") is Some(Array(references)) &&
      atoms[0] is Array(first_atom) &&
      atoms[1] is Array(second_atom) &&
      references[0] is Array(reference) else {
      fail("missing witness rows")
    }
    match corruption {
      0 => atoms.remove(0) |> ignore
      1 => first_atom[2] = 0
      2 => second_atom[0] = first_atom[0]
      3 => reference[5] = first_atom[0]
      _ => reference[4] = 1.5
    }
    assert_true(@mini.PlaybackInput::decode_wire(json.stringify()) is Err(_))
  }
}

///|
test "a wire without a draft is text; anything else it carries is rejected" {
  let input = wire_test_input("note(\"60\")")
  let tracked = @json.parse(input.encode_wire())
  guard tracked is Object(fields) && fields.get("draft") is Some(Object(draft)) else {
    fail("expected a draft")
  }
  fields["extra"] = true
  assert_true(@mini.PlaybackInput::decode_wire(tracked.stringify()) is Err(_))
  ignore(fields.remove("extra"))
  draft["extra"] = true
  assert_true(@mini.PlaybackInput::decode_wire(tracked.stringify()) is Err(_))
  ignore(draft.remove("extra"))
  ignore(draft.remove("sourceMap"))
  assert_true(@mini.PlaybackInput::decode_wire(tracked.stringify()) is Err(_))
  fields["draft"] = Json::null()
  assert_true(@mini.PlaybackInput::decode_wire(tracked.stringify()) is Err(_))
  let schema_1 = "{\"schema\":1,\"kind\":\"text\",\"text\":\"note(\\\"60\\\")\"}"
  assert_true(@mini.PlaybackInput::decode_wire(schema_1) is Err(_))
  // Text without a draft decodes to a fresh source map of its own.
  let text = @mini.PlaybackInput::text("note(\"60\")")
  let wire = "{\"schema\":2,\"text\":\"note(\\\"60\\\")\"}"
  guard @mini.PlaybackInput::decode_wire(wire) is Ok(runtime) else {
    fail("expected text decode")
  }
  // Each decode takes an epoch of its own.
  assert_true(runtime.encode_wire() != text.encode_wire())
  ignore(runtime.compile_program())
  // Encoding it carries the draft it was given.
  guard @json.parse(runtime.encode_wire()) is Object(encoded) else {
    fail("expected object")
  }
  assert_true(encoded.get("draft") is Some(Object(_)))
}

///|
test "wire validates safe integers versions and input bounds" {
  let input = wire_test_input("s(\"bd\")")
  for invalid in [0.0, -1.0, 1.5, 9007199254740992.0] {
    let json = @json.parse(input.encode_wire())
    guard json is Object(fields) &&
      fields.get("draft") is Some(Object(draft)) &&
      draft.get("version") is Some(version) &&
      draft.get("sourceMap") is Some(Object(sources)) else {
      fail("expected tracked input")
    }
    draft["version"] = [Json(invalid), 0]
    assert_true(@mini.PlaybackInput::decode_wire(json.stringify()) is Err(_))
    draft["version"] = version
    sources["epoch"] = Json(invalid)
    assert_true(@mini.PlaybackInput::decode_wire(json.stringify()) is Err(_))
  }
  assert_true(
    @mini.PlaybackInput::decode_wire(
      @mini.PlaybackInput::text(" ".repeat(8193)).encode_wire(),
    )
    is Err(_),
  )
  assert_true(@mini.PlaybackInput::decode_wire("[".repeat(1025)) is Err(_))
}

///|
test "wire preserves rotated source epochs independently of document versions" {
  let text = "let tone = note(\"60\"); tone"
  let arc = @time.Span(@time.Rational::from_int(0), @time.Rational::from_int(1))
  for
    interruption in [
      "song(section(\"a\",1,note(\"60\")),part(\"p\",\"a\"))",
      " ".repeat(8193),
    ] {
    let draft = @mini.Draft(text)
    guard draft.prepare_playback() is Ok(initial) else {
      fail("expected input")
    }
    let old_origin = TestOrigin::from_event(
      query_program(wire_test_program(initial), arc)[0],
    )
    for replacement in [interruption, text] {
      let state = draft.state()
      guard draft.edit(
          @mini.EditTransaction::EditTransaction(base=state.version(), edits=[
            @mini.TextEdit::TextEdit(
              from=0,
              to=state.text().length(),
              inserted=replacement,
            ),
          ]),
        )
        is Ok(_) else {
        fail("expected edit")
      }
    }
    guard draft.prepare_playback() is Ok(input) else {
      fail("expected restored input")
    }
    let expected = TestOrigin::from_event(
      query_program(wire_test_program(input), arc)[0],
    )
    guard @mini.PlaybackInput::decode_wire(input.encode_wire()) is Ok(decoded) else {
      fail("expected transported input")
    }
    let actual = TestOrigin::from_event(
      query_program(wire_test_program(decoded), arc)[0],
    )
    assert_eq(decoded.encode_wire(), input.encode_wire())
    assert_eq(actual, expected)
    assert_true(actual.atom().epoch() != old_origin.atom().epoch())
    assert_true(actual.locate_in(draft) is Located(_, _))
    assert_true(old_origin.locate_in(draft) is Unavailable(SourceReset))
  }
}

///|
test "Song source maps preserve literal frame identities on the wire" {
  let text = "song(section(\"a\",1,note(\"60\")),part(\"a1\",\"a\"))"
  let draft = @mini.Draft(text)
  guard draft.prepare_playback() is Ok(input) else {
    fail("expected tracked Song playback")
  }
  let original = @json.parse(input.encode_wire())
  guard original is Object(original_fields) &&
    original_fields.get("draft") is Some(Object(original_draft)) &&
    original_draft.get("sourceMap") is Some(Object(source_map)) &&
    source_map.get("literals")
    is Some(
      Array(
        [
          Array(
            [Number(serial, ..), String("note"), Number(25, ..), Number(27, ..)],
          ),
        ],
      ),
    ) else {
    fail("expected recognized Song section literal")
  }
  guard @mini.PlaybackInput::decode_wire(input.encode_wire()) is Ok(decoded) else {
    fail("expected decoded Song source map")
  }
  let roundtrip = @json.parse(decoded.encode_wire())
  guard roundtrip is Object(roundtrip_fields) &&
    roundtrip_fields.get("draft") is Some(Object(roundtrip_draft)) &&
    roundtrip_draft.get("sourceMap") is Some(Object(roundtrip_map)) &&
    roundtrip_map.get("literals")
    is Some(
      Array(
        [
          Array(
            [
              Number(roundtrip_serial, ..),
              String("note"),
              Number(25, ..),
              Number(27, ..),
            ],
          ),
        ],
      ),
    ) else {
    fail("expected transported Song literal witness")
  }
  assert_true(serial == roundtrip_serial)
}
