///|
test "notation projection ties repeated events to exact source atoms" {
  let output = @json.parse(
    project_notation(factory_catalog(), "note", "[60 64]*2"),
  )
  guard output is Object(fields) &&
    fields.get("error") == Some(Json::null()) &&
    fields.get("nodes") is Some(Array(nodes)) &&
    fields.get("events") is Some(Array(events)) &&
    fields.get("rests") is Some(Array(rests)) else {
    fail("expected successful source projection")
  }
  assert_true(rests.is_empty())
  assert_eq(events.length(), 4)
  let source_node = fn(index : Int32) -> Json raise {
    guard events[index] is Object(event) && event.get("node") is Some(node) else {
      fail("projected event is missing its source atom")
    }
    node
  }
  assert_true(source_node(0) == source_node(2))
  assert_true(source_node(1) == source_node(3))
  assert_true(source_node(0) != source_node(1))
  guard events[0] is Object(first) &&
    first.get("start") == Some(Json::number(0.0)) &&
    first.get("end") == Some(Json::number(0.25)) &&
    first.get("pitch") == Some(Json::number(60.0)) &&
    events[1] is Object(second) &&
    second.get("start") == Some(Json::number(0.25)) &&
    second.get("end") == Some(Json::number(0.5)) &&
    second.get("pitch") == Some(Json::number(64.0)) else {
    fail("ordinary note events should preserve their compiled timing and pitch")
  }
  assert_true(nodes.length() >= 4)
}

///|
test "invalid notation projections return errors without fabricated events" {
  let output = @json.parse(
    project_notation(factory_catalog(), "note", "60 ! 64"),
  )
  guard output is Object(fields) &&
    fields.get("error") is Some(String(_)) &&
    fields.get("roots") is Some(Array(roots)) &&
    fields.get("nodes") is Some(Array(nodes)) &&
    fields.get("events") is Some(Array(events)) &&
    fields.get("rests") is Some(Array(rests)) &&
    fields.get("span") is Some(Number(span, ..)) else {
    fail("expected error projection shape")
  }
  assert_eq(roots.length(), 0)
  assert_true(events.is_empty())
  assert_true(rests.is_empty())
  assert_eq(nodes.length(), 0)
  assert_true(span == 1.0)
}

///|
test "weighted and nested repeated rests retain source identity and compiled time" {
  let weighted = @json.parse(
    project_notation(factory_catalog(), "note", "60@2 ~@2 64"),
  )
  guard weighted is Object(fields) &&
    fields.get("events") is Some(Array(events)) &&
    fields.get("rests") is Some(Array(rests)) &&
    fields.get("nodes") is Some(Array(nodes)) else {
    fail("expected weighted rest projection")
  }
  assert_eq(events.length(), 2)
  assert_eq(rests.length(), 1)
  guard rests[0] is Object(rest) &&
    rest.get("node") is Some(Number(node_index, ..)) &&
    rest.get("start") is Some(Number(start, ..)) &&
    rest.get("end") is Some(Number(end_, ..)) &&
    rest.get("pitch") == Some(Json::null()) else {
    fail("compiled rest occurrence should map to its rest atom with null pitch")
  }
  assert_true(start > 0.399 && start < 0.401)
  assert_true(end_ > 0.799 && end_ < 0.801)
  guard nodes[node_index.to_int()] is Object(rest_node) &&
    rest_node.get("kind") == Some(Json("atom")) &&
    rest_node.get("value") == Some(Json("~")) else {
    fail("rest occurrence must reference the original rest source atom")
  }
  let nested = @json.parse(
    project_notation(factory_catalog(), "note", "[~@2 60]*2"),
  )
  guard nested is Object(nested_fields) &&
    nested_fields.get("events") is Some(Array(nested_events)) &&
    nested_fields.get("rests") is Some(Array(nested_rests)) else {
    fail("expected nested repeated rest projection")
  }
  assert_eq(nested_events.length(), 2)
  assert_eq(nested_rests.length(), 2)
  guard nested_rests[0] is Object(first) &&
    first.get("node") is Some(first_node) &&
    first.get("start") is Some(Number(first_start, ..)) &&
    first.get("end") is Some(Number(first_end, ..)) &&
    nested_rests[1] is Object(second) &&
    second.get("node") is Some(second_node) &&
    second.get("start") is Some(Number(second_start, ..)) &&
    second.get("end") is Some(Number(second_end, ..)) else {
    fail("nested repeat rest occurrence is missing its exact timing or source")
  }
  assert_true(first_node == second_node)
  assert_true(first_start == 0.0 && second_start == 0.5)
  assert_true(first_end > 0.333 && first_end < 0.334)
  assert_true(second_end > 0.833 && second_end < 0.834)
}

///|
test "all-rest phrase projects usable timed occurrences" {
  let output = @json.parse(project_notation(factory_catalog(), "note", "~@2 ~"))
  guard output is Object(fields) &&
    fields.get("events") is Some(Array(events)) &&
    fields.get("rests") is Some(Array(rests)) &&
    fields.get("nodes") is Some(Array(nodes)) else {
    fail("expected all-rest projection")
  }
  assert_true(events.is_empty())
  assert_eq(rests.length(), 2)
  guard rests[0] is Object(first) &&
    first.get("node") is Some(Number(first_node, ..)) &&
    first.get("start") is Some(Number(first_start, ..)) &&
    first.get("end") is Some(Number(first_end, ..)) &&
    first.get("pitch") == Some(Json::null()) &&
    rests[1] is Object(second) &&
    second.get("node") is Some(Number(second_node, ..)) &&
    second.get("start") is Some(Number(second_start, ..)) &&
    second.get("end") is Some(Number(second_end, ..)) else {
    fail(
      "all-rest phrase should preserve each original atom and occurrence timing",
    )
  }
  assert_true(first_node != second_node)
  assert_true(
    first_start == 0.0 && second_start > 0.666 && second_start < 0.667,
  )
  assert_true(first_end > 0.666 && first_end < 0.667 && second_end == 1.0)
  guard nodes[first_node.to_int()] is Object(first_source) &&
    nodes[second_node.to_int()] is Object(second_source) &&
    first_source.get("value") == Some(Json("~")) &&
    second_source.get("value") == Some(Json("~")) else {
    fail("all-rest event mappings must refer to source rest atoms")
  }
}

///|
test "notation projection compiles drum and chord origins" {
  let drums = @json.parse(
    project_notation(factory_catalog(), "sound", "bd*2 ~"),
  )
  guard drums is Object(drum_fields) &&
    drum_fields.get("events") is Some(Array(drum_events)) &&
    drum_fields.get("rests") is Some(Array(drum_rests)) else {
    fail("expected drum projection events")
  }
  assert_true(drum_rests.is_empty())
  assert_eq(drum_events.length(), 2)
  guard drum_events[0] is Object(first_drum) &&
    first_drum.get("pitch") == Some(Json::number(60.0)) else {
    fail("a drum is projected at its root pitch")
  }
  let chords = @json.parse(project_notation(factory_catalog(), "chord", "C*2"))
  guard chords is Object(chord_fields) &&
    chord_fields.get("events") is Some(Array(chord_events)) &&
    chord_fields.get("rests") is Some(Array(chord_rests)) else {
    fail("expected chord projection events")
  }
  assert_true(chord_rests.is_empty())
  assert_eq(chord_events.length(), 6)
  guard chord_events[0] is Object(first_chord) &&
    first_chord.get("node") is Some(first_node) &&
    chord_events[3] is Object(repeated_chord) &&
    repeated_chord.get("node") is Some(repeated_node) else {
    fail("chord projection event is missing its source atom")
  }
  assert_true(first_node == repeated_node)
}

///|
test "explicit chord projection keeps all pitches on one complete source atom" {
  let output = @json.parse(
    project_notation(factory_catalog(), "chord", "{60,63,68}@2*2"),
  )
  guard output is Object(fields) &&
    fields.get("events") is Some(Array(events)) &&
    fields.get("nodes") is Some(Array(nodes)) else {
    fail("expected explicit chord projection")
  }
  assert_eq(events.length(), 6)
  guard events[0] is Object(first_event) &&
    first_event.get("node") is Some(first_node) &&
    events[3] is Object(repeated_event) &&
    repeated_event.get("node") is Some(repeated_node) &&
    first_node is Number(node_number, ..) else {
    fail("explicit chord voices must refer to a source atom")
  }
  assert_true(first_node == repeated_node)
  guard nodes[node_number.to_int()] is Object(atom) &&
    atom.get("value") == Some(Json("{60,63,68}")) &&
    atom.get("from") == Some(Json(0)) &&
    atom.get("baseTo") == Some(Json(10)) &&
    atom.get("end") == Some(Json(14)) else {
    fail("explicit chord projection must retain its full source span")
  }
}

///|
test "rest probes share the projection event and expansion bounds" {
  let boundary = @json.parse(
    project_notation(factory_catalog(), "note", "[~ 60]*128"),
  )
  guard boundary is Object(fields) &&
    fields.get("error") == Some(Json::null()) &&
    fields.get("events") is Some(Array(events)) &&
    fields.get("rests") is Some(Array(rests)) else {
    fail("expected a projection at the combined event limit")
  }
  assert_eq(events.length(), 128)
  assert_eq(rests.length(), 128)
  for content in ["[~ 60]*129", "[~*256 ~*256]*16"] {
    let rejected = @json.parse(
      project_notation(factory_catalog(), "note", content),
    )
    guard rejected is Object(fields) &&
      fields.get("error") is Some(String(_)) &&
      fields.get("events") is Some(Array([])) &&
      fields.get("rests") is Some(Array([])) else {
      fail("oversized rest projections must fail without partial geometry")
    }
  }
}

///|
fn first_literal_frame_serial(input : @mini.PlaybackInput) -> Json raise {
  guard @json.parse(input.encode_wire()) is Object(wire) &&
    wire.get("draft") is Some(Object(draft)) &&
    draft.get("sourceMap") is Some(Object(source_map)) &&
    source_map.get("literals") is Some(Array([Array([serial, ..]), ..])) else {
    fail("expected literal frame in playback wire")
  }
  serial
}

///|
test "onset lookup keeps exact references but retires edited literal geometry" {
  let draft = @mini.Draft("let motif = note(\"60\"); motif") catch {
    _ => fail("expected draft")
  }
  guard draft.prepare_playback() is Ok(input) else {
    fail("expected prepared exact pattern")
  }
  let program = input.compile_program()
  let arc = @time.Span(@time.Rational::from_int(0), @time.Rational::from_int(1))
  let source_event = @score.ScoreVM().events(program, during=arc)[0]
  guard source_event.atom is Some(atom) else {
    fail("expected source atom provenance")
  }
  let frame_serial = first_literal_frame_serial(input)
  let bindings : Array[@score.ReferenceBinding] = []
  for anchor in source_event.references {
    if anchor.binding is Some(binding) {
      bindings.push(binding)
    }
  }
  let row : Array[Json] = [
    Json::number(5.0),
    Json(atom.epoch().serial().to_double()),
    Json(atom.serial().to_double()),
    frame_serial,
    Json(source_event.whole.start.to_double()),
    Json(authored_pitch(source_event.value)),
    Json(bindings.length()),
  ]
  for binding in bindings {
    row.push(Json(binding.reference().serial().to_double()))
    row.push(Json(binding.binding().serial().to_double()))
    row.push(Json(binding.definition().serial().to_double()))
  }
  let decoded = @json.parse(
    locate_onsets(draft, Json::array([Json::array(row)]).stringify()),
  )
  guard decoded is Array([Object(fields)]) &&
    fields.get("from") is Some(Number(from, ..)) &&
    fields.get("to") is Some(Number(to, ..)) &&
    fields.get("references") is Some(Array(references)) &&
    fields.get("notation") is Some(Object(notation)) &&
    notation.get("from") is Some(Number(notation_from, ..)) &&
    notation.get("to") is Some(Number(notation_to, ..)) &&
    notation.get("start") is Some(Number(start, ..)) &&
    notation.get("pitch") is Some(Number(pitch, ..)) else {
    fail("expected exact atom and notation location wire result")
  }
  assert_true(from == 18.0 && to == 20.0)
  guard references is [Object(reference)] else {
    fail("expected traversed motif reference")
  }
  assert_true(reference.get("from") == Some(Json::number(24.0)))
  assert_true(reference.get("to") == Some(Json::number(29.0)))
  assert_true(notation_from == 18.0 && notation_to == 20.0)
  assert_true(start == 0.0 && pitch == 60.0)
  guard @json.parse(draft_state(draft)) is Object(state) &&
    state.get("version") is Some(version) else {
    fail("expected draft version")
  }
  let edit : Json = {
    "base": version,
    "edits": Json::array([
      {
        "from": Json::number(20.0),
        "to": Json::number(20.0),
        "inserted": Json::string("*2"),
      },
    ]),
  }
  ignore(edit_draft(draft, edit.stringify()))
  let moved = @json.parse(
    locate_onsets(draft, Json::array([Json::array(row)]).stringify()),
  )
  guard moved is Array([Object(fields)]) &&
    fields.get("references") is Some(Array([Object(reference)])) else {
    fail("unchanged atom and binding must remain represented")
  }
  assert_true(fields.get("from") == Some(Json::number(18.0)))
  assert_true(fields.get("to") == Some(Json::number(20.0)))
  assert_true(reference.get("from") == Some(Json::number(26.0)))
  assert_true(reference.get("to") == Some(Json::number(31.0)))
  assert_true(fields.get("notation") == Some(Json::null()))
}

///|
test "an onset is located by its pitch, negative or a root" {
  for
    (text, pitch, from) in [
      ("note(\"-1\")", Json::number(-1.0), 6.0),
      ("s(\"hh\")", Json::number(60.0), 3.0),
    ] {
    let draft = @mini.Draft(text)
    guard draft.prepare_playback() is Ok(input) else {
      fail("expected tracked playback: \{draft_state(draft)}")
    }
    let program = input.compile_program()
    let event = @score.ScoreVM().events(
        program,
        during=@time.Span(
          @time.Rational::from_int(0),
          @time.Rational::from_int(1),
        ),
      )[0]
    guard event.atom is Some(atom) else { fail("expected source atom") }
    let frame_serial = first_literal_frame_serial(input)
    let wire_pitch = Json(event.value.note.pitch)
    assert_true(wire_pitch == pitch)
    let row : Json = [
      0,
      Json(atom.epoch().serial().to_double()),
      Json(atom.serial().to_double()),
      frame_serial,
      Json(event.whole.start.to_double()),
      wire_pitch,
      0,
    ]
    guard @json.parse(locate_onsets(draft, Json::array([row]).stringify()))
      is Array([Object(fields)]) &&
      fields.get("notation") is Some(Object(notation)) else {
      fail("expected located onset for every atom")
    }
    assert_true(notation.get("pitch") == Some(pitch))
    assert_true(fields.get("from") == Some(Json::number(from)))
    assert_true(fields.get("to") == Some(Json::number(from + 2.0)))
  }
}

///|
test "control nesting names every control's rule" {
  guard @json.parse(control_nesting()) is Object(rules) else {
    fail("expected a JSON object")
  }
  let controls = @control.Control::all()
  assert_eq(rules.length(), controls.length())
  for control in controls {
    let name = control.name()
    assert_eq(
      rules.get(name),
      Some(Json::string(control.nesting().name())),
      msg=name,
    )
  }
  assert_eq(rules.get("gain"), Some(Json::string("multiply")))
  assert_eq(rules.get("gate_ratio"), Some(Json::string("multiply")))
  assert_eq(rules.get("lpf"), Some(Json::string("override")))
  assert_eq(rules.get("lpf_resonance"), Some(Json::string("override")))
  assert_eq(rules.get("delay"), Some(Json::string("override")))
}

///|
/// The pitch of an exact event.
fn authored_pitch(event : @score.ScoreEvent) -> Double {
  event.note.pitch
}

///|
test "draft_state reports positioned warnings without setting problem" {
  let clean = @mini.Draft("s(\"bd sd\").gain(0.8)")
  guard @json.parse(draft_state(clean))
    is { "problem": Null, "warnings": Array([]), .. } else {
    fail("expected no warnings for clean score: \{draft_state(clean)}")
  }

  let warned = @mini.Draft("note(\"D5 F5 A5 G5\").s(\"piano_c4\").pan(2)")
  guard @json.parse(draft_state(warned))
    is {
      "problem": Null,
      "warnings": [
        {
          "at": Number(34.0, ..),
          "message": String(
            "pan 2 is past the right edge (1); voices reject pan outside -1 to 1",
          ),
          ..
        },
      ],
      ..
    } else {
    fail("expected pan warning in draft_state: \{draft_state(warned)}")
  }
}

///|
test "extended, slash, and named-pitch chord projection preserves full spans and pitches" {
  let parsed = @json.parse(
    project_notation(
      factory_catalog(),
      "chord",
      "Abmaj7#11 Cm9/G {C3,Eb3,G3,Bb3,D4}",
    ),
  )
  guard parsed is Object(fields) &&
    fields.get("nodes") is Some(Array(nodes)) &&
    fields.get("events") is Some(Array(events)) else {
    fail("expected extended chord projection")
  }
  // 5 (Abmaj7#11) + 6 (Cm9/G) + 5 ({C3,Eb3,G3,Bb3,D4}) = 16 events
  assert_eq(events.length(), 16)
  let atom_values : Array[String] = []
  for node in nodes {
    if node is Object(n) &&
      n.get("kind") is Some(String("atom")) &&
      n.get("value") is Some(String(v)) {
      atom_values.push(v)
    }
  }
  assert_eq(atom_values, ["Abmaj7#11", "Cm9/G", "{C3,Eb3,G3,Bb3,D4}"])
}

///|
test "draft signals distinguish an unrepresentable preview from no curves" {
  let source =
    #|song(section("a", 1/999983, note("60").gain(saw.fast(0.9999997))),
    #|     part("p", "a", 1/999979))
  let draft = @mini.Draft(source)
  let checked = Ok(draft.signal_graphs(buckets=48)) catch { e => Err(e) }
  assert_true(checked is Err(Query(TimeOverflow)))
  let failed = @json.parse(draft_signals(draft))
  guard failed is Object(fields) else { fail("expected a preview result") }
  assert_true(fields.get("ok") is Some(False))
  assert_true(fields.get("message") is Some(String(_)))
  assert_true(fields.get("graphs") is None)
  let empty = @json.parse(draft_signals(@mini.Draft("silence()")))
  guard empty is Object(fields) else { fail("expected a preview result") }
  assert_true(fields.get("ok") is Some(True))
  assert_true(fields.get("graphs") is Some(Array([])))
}

///|
test "browser score ABI forwards per-pool voice counts and rejects BlockReads with PoolFollowers" {
  let pools = 1 + @sound.standard_instruments.length()
  let all_controls_mask = (1U << @control.Control::all().length()) - 1U
  let memory = @build.arena_words(@build.HEADER_WORDS + @build.SLOT_WORDS)
  let a = @build.view_words(memory)
  a[0] = 1
  a[@build.RATE] = 48000
  a[@build.FRAMES] = 128
  a[@build.POOLS] = pools
  for i in 0..<pools {
    a[@build.MASKS + i] = all_controls_mask.reinterpret_as_int()
    a[@build.pool_voices_slot(pools, i)] = 5000
  }
  let request = profile(a)
  assert_eq(request.pools.length(), pools)
  assert_eq(request.pools[0].max_voices, 5000)
  assert_eq(request.pools[pools - 1].max_voices, 5000)
  let source =
    #|let pad_layer = note("C4 E4 G4").s("pad").lpf(sine.range(400, 2400).slow(4));
    #|let bass_layer = note("C2 G2").s("bass").gain(sine.range(0.4, 0.9));
    #|song(
    #|  section("dense_intro", 16, pad_layer + bass_layer),
    #|  section("quiet_outro", 16, note("C4")),
    #|  part("a", "dense_intro", 0),
    #|  part("b", "quiet_outro", 16)
    #|)
  let wire : Json = { "schema": 2, "text": Json(source) }
  let input = @mini.PlaybackInput::decode_wire(
    wire.stringify(),
    catalog=factory_catalog(),
  ).unwrap()
  let compiled = Ok(@mini.PreparedScore::from_input(input).compile(request)) catch {
    problem => Err(problem)
  }
  guard compiled is Err(OverLimit(PlaybackBudget(detail))) else {
    fail("expected OverLimit(PlaybackBudget) from browser profile compile")
  }
  assert_eq(detail.budget, BlockReads)
  let has_pool_followers = detail.heaviest
    .iter()
    .any(item => item.source is PoolFollowers(..))
  assert_true(has_pool_followers)
  let submit = connect_publisher(memory)
  let response = @json.parse(
    submit(1, 0, true, wire.stringify(), factory_catalog()),
  )
  guard response is Object(fields) &&
    fields.get("kind") == Some(Json::string("over-limit")) &&
    fields.get("message") is Some(String(message)) else {
    fail(
      "expected over-limit JSON from connect_publisher: \{response.stringify()}",
    )
  }
  assert_true(
    message.contains("over the limit for control reads (") &&
    message.contains(" of 8192") &&
    message.contains("signals on held "),
  )
  // Control: the same score publishes cleanly when each pool has 1 voice,
  // proving rejection above comes from ABI-supplied pool_voices.
  let small_memory = @build.arena_words(@build.HEADER_WORDS + @build.SLOT_WORDS)
  let small_a = @build.view_words(small_memory)
  small_a[0] = 1
  small_a[@build.RATE] = 48000
  small_a[@build.FRAMES] = 128
  small_a[@build.POOLS] = pools
  for i in 0..<pools {
    small_a[@build.MASKS + i] = all_controls_mask.reinterpret_as_int()
    small_a[@build.pool_voices_slot(pools, i)] = 1
  }
  let submit_small = connect_publisher(small_memory)
  assert_eq(
    submit_small(1, 0, true, wire.stringify(), factory_catalog()),
    "published",
  )
}

///|
test "header_fits_pools rejects non-positive, oversized, and overflowing pool counts" {
  assert_false(@build.header_fits_pools(-1))
  assert_false(@build.header_fits_pools(0))
  assert_true(@build.header_fits_pools(1))
  let max_pools = (@build.HEADER_WORDS - @build.MASKS) / 2
  assert_true(@build.header_fits_pools(max_pools))
  assert_false(@build.header_fits_pools(max_pools + 1))
  assert_false(@build.header_fits_pools(0x4000_0000))
  assert_false(@build.header_fits_pools(0x7fff_ffff))
}

///|
test "panic PoolProfile rejects zero max_voices" {
  ignore(@compiled.PoolProfile(keys=[], max_voices=0))
}

///|
test "panic WarmupPool rejects zero max_voices" {
  ignore(WarmupPool(mask=0U, max_voices=0))
}
