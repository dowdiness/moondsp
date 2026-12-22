///|
const HELD_NOTE : String = "note(\"60\").slow(8)"

///|
test "closing the owner discards source and subsequent operations reject" {
  assert_true(player_init_for_test())
  assert_eq(submit_for_test(HELD_NOTE), 0)
  player_reset()
  assert_false(player_play())
  assert_eq(submit_for_test(HELD_NOTE, restart=false), 1)
  assert_true(player_init_for_test())
  assert_false(player_play())
  render_for_test(1)
  assert_eq(output_energy(), 0.0)
}

///|
test "playback diagnostics preserve UTF-16 code units" {
  assert_true(player_init_for_test())
  assert_eq(
    submit_for_test("song(section(\"a\",0,s(\"bd\")),part(\"a1\",\"a\"))"),
    1,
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
  assert_eq(submit_wire_for_test(input.encode_wire(), restart=true), 0)
  render_for_test(8)
  let next = "note(\"72\").slow(8)"
  let next_draft = @mini.Draft(next)
  guard next_draft.prepare_playback() is Ok(candidate) else {
    fail("expected candidate")
  }
  assert_eq(submit_wire_for_test(candidate.encode_wire(), restart=false), 0)
  let json = @json.parse(candidate.encode_wire())
  guard json is Object(fields) &&
    fields.get("draft") is Some(Object(draft)) &&
    draft.get("sourceMap") is Some(Object(sources)) else {
    fail("missing exact witness")
  }
  sources["atoms"] = []
  assert_eq(submit_wire_for_test(json.stringify(), restart=true), 1)
  assert_position(1024)
  render_for_test(1)
  assert_true(output_energy() > 0.01)
}

///|
/// The exports map the player's states, kinds and errors to the codes and
/// messages the Worklet reads: states 0-4 here (Fault is 5), modes, command
/// results 0/1/2, and the last diagnostic.
test "exports map player states, modes and errors to their codes" {
  assert_true(player_init_for_test())
  assert_eq(player_state(), 0)
  assert_true(player_mode_kind() is None)
  assert_eq(submit_for_test(HELD_NOTE, restart=false), 0)
  assert_eq(player_state(), 1)
  assert_true(player_mode_kind() is Some(Pattern))
  assert_true(player_play())
  assert_eq(player_state(), 2)
  assert_true(player_pause())
  assert_eq(player_state(), 3)
  let song = "song(section(\"a\",8,note(\"60\")),part(\"a1\",\"a\"))"
  assert_eq(submit_for_test(song), 0)
  assert_eq(player_state(), 2)
  assert_true(player_mode_kind() is Some(Song))
  let longer = "song(section(\"a\",9,note(\"60\")),part(\"a1\",\"a\"))"
  assert_eq(submit_for_test(longer, restart=false), 2)
  // The JS controller translates decision 2 into a message. The audio
  // host keeps playing the accepted song without a transport error.
  assert_eq(player_state(), 2)
  assert_true(player_mode_kind() is Some(Song))
  assert_eq(playback_host.last_error, "")
  assert_eq(submit_for_test("bpm(0); " + song), 1)
  assert_true(playback_host.last_error != "")
  assert_eq(player_bpm(), 120.0)
  assert_eq(submit_for_test("bpm(90); " + song), 0)
  assert_eq(playback_host.last_error, "")
  assert_eq(player_bpm(), 90.0)
  let short = "song(section(\"a\",1/200,note(\"60\")),part(\"a1\",\"a\"))"
  assert_eq(submit_for_test(short), 0)
  assert_eq(player_bpm(), 120.0)
  for _ in 0..<4 {
    assert_true(player_process())
  }
  assert_eq(player_state(), 4)
  assert_eq(submit_for_test("note(\"60\""), 1)
  assert_true(playback_host.last_error != "")
}

///|
test "player_reset clears sample name errors and last error" {
  assert_true(player_init_for_test())
  assert_eq(submit_for_test("note(\"60\""), 1)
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
  assert_eq(submit_for_test(HELD_NOTE), 0)
  assert_eq(playback_host.last_error, "")
}

///|
test "player_pool_voices reports positive voice counts for every pool" {
  assert_true(player_init_for_test())
  let memory = @build.arena_words(@build.HEADER_WORDS + @build.SLOT_WORDS)
  connect_test_memory(@build.view_words(memory))
  let pools = player_pools()
  assert_true(pools >= 1)
  for i in 0..<pools {
    assert_true(player_pool_voices(i) >= 1)
  }
}
