///|
const HELD_NOTE : String = "note(\"60\").slow(8)"

///|
test "closing the owner discards source and subsequent operations reject" {
  assert_true(player_init_for_test())
  assert_eq(submit_for_test(HELD_NOTE), Accepted)
  player_reset()
  assert_eq(start_again(() => ()), Rejected)
  assert_eq(submit_for_test(HELD_NOTE, restart=false), Rejected)
  assert_true(player_init_for_test())
  assert_eq(start_again(() => ()), Rejected)
  render_for_test(1)
  assert_eq(output_energy(), 0.0)
}

///|
test "playback diagnostics preserve UTF-16 code units" {
  assert_true(player_init_for_test())
  assert_eq(
    submit_for_test("song(section(\"a\",0,s(\"bd\")),part(\"a1\",\"a\"))"),
    Problem,
  )
  let message = playback_host.last_error
  assert_true(message.contains("positive length"))
  assert_eq(player_error_length(), message.length())
  for i in 0..<message.length() {
    assert_eq(player_error_char(i), message[i].to_int())
  }
}

///|
test "exact wire rejects broken witnesses atomically and accepts UTF16 source spans" {
  assert_true(player_init_for_test())
  let original = "/* \u{10400} */ " + HELD_NOTE
  let draft = @mini.Draft(original)
  guard draft.prepare_playback() is Ok(input) else {
    fail("expected tracked input")
  }
  assert_eq(submit_wire_for_test(input.encode_wire(), restart=true), Accepted)
  render_for_test(8)
  let next = "note(\"72\").slow(8)"
  let next_draft = @mini.Draft(next)
  guard next_draft.prepare_playback() is Ok(candidate) else {
    fail("expected candidate")
  }
  assert_eq(
    submit_wire_for_test(candidate.encode_wire(), restart=false),
    Accepted,
  )
  let json = @json.parse(candidate.encode_wire())
  guard json is Object(fields) &&
    fields.get("draft") is Some(Object(draft)) &&
    draft.get("sourceMap") is Some(Object(sources)) else {
    fail("missing exact witness")
  }
  sources["atoms"] = []
  assert_eq(submit_wire_for_test(json.stringify(), restart=true), Problem)
  assert_position(1024)
  render_for_test(1)
  assert_true(output_energy() > 0.01)
}

///|
/// The exports map the player's states, kinds and errors to the codes and
/// messages that the page reads: states here but Paused, which the page keeps
/// to itself (3), and Fault (5), modes, and the last diagnostic.
test "exports map player states, modes and errors to their codes" {
  assert_true(player_init_for_test())
  assert_eq(player_state(), 0)
  assert_true(player_mode_kind() is None)
  assert_eq(submit_for_test(HELD_NOTE, restart=false), Accepted)
  assert_eq(player_state(), 1)
  assert_true(player_mode_kind() is Some(Pattern))
  assert_eq(start_again(() => ()), Accepted)
  assert_eq(player_state(), 2)
  let song = "song(section(\"a\",8,note(\"60\")),part(\"a1\",\"a\"))"
  assert_eq(submit_for_test(song), Accepted)
  assert_eq(player_state(), 2)
  assert_true(player_mode_kind() is Some(Song))
  let longer = "song(section(\"a\",9,note(\"60\")),part(\"a1\",\"a\"))"
  assert_eq(submit_for_test(longer, restart=false), RestartRequired)
  // The accepted song goes on.
  assert_eq(player_state(), 2)
  assert_true(player_mode_kind() is Some(Song))
  assert_true(playback_host.last_error.contains("restart required"))
  assert_eq(submit_for_test("bpm(0); " + song), Problem)
  assert_true(playback_host.last_error != "")
  assert_eq(player_bpm(), 120.0)
  assert_eq(submit_for_test("bpm(90); " + song), Accepted)
  assert_eq(playback_host.last_error, "")
  assert_eq(player_bpm(), 90.0)
  let short = "song(section(\"a\",1/200,note(\"60\")),part(\"a1\",\"a\"))"
  assert_eq(submit_for_test(short), Accepted)
  assert_eq(player_bpm(), 120.0)
  for _ in 0..<4 {
    assert_true(player_process())
  }
  assert_eq(player_state(), 4)
  assert_eq(submit_for_test("note(\"60\""), Problem)
  assert_true(playback_host.last_error != "")
}

///|
test "player_reset clears sample name errors and last error" {
  assert_true(player_init_for_test())
  assert_eq(submit_for_test("note(\"60\""), Problem)
  assert_true(playback_host.last_error != "")
  // Poison the input buffer via an out-of-range code unit.
  sample_clear_name()
  sample_push_char(-1)
  assert_true(playback_host.input.invalid)
  // Resetting the graph must clear both the input error and the last error.
  player_reset()
  assert_false(playback_host.input.invalid)
  assert_eq(playback_host.last_error, "")
  assert_true(player_init_for_test())
  assert_eq(submit_for_test(HELD_NOTE), Accepted)
  assert_eq(playback_host.last_error, "")
}
