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
test "a text with the identities of another is refused, and the old one goes on" {
  assert_true(player_init_for_test())
  let original = "/* \u{10400} */ " + HELD_NOTE
  let identities = identities_for_test(original)
  assert_eq(submit_for_test(original, identities~), Accepted)
  render_for_test(8)
  let next = "note(\"72\").slow(8)"
  let identities = identities_for_test(next)
  assert_eq(submit_for_test(next, identities~, restart=false), Accepted)
  assert_eq(submit_for_test(next, identities=identities[1:]), Problem)
  assert_eq(submit_for_test(next + ".gain(sine)", identities~), Problem)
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
test "player_reset clears the last error" {
  assert_true(player_init_for_test())
  assert_eq(submit_for_test("note(\"60\""), Problem)
  assert_true(playback_host.last_error != "")
  player_reset()
  assert_eq(playback_host.last_error, "")
  assert_true(player_init_for_test())
  assert_eq(submit_for_test(HELD_NOTE), Accepted)
  assert_eq(playback_host.last_error, "")
}

///|
test "the exports tell each part that plays, and 0 past the last" {
  assert_true(player_init_for_test())
  assert_eq(
    submit_for_test(
      "song(section(\"a\", 4, note(\"60\")), part(\"low\", \"a\"), part(\"サビ\", \"a\", 1))",
    ),
    Accepted,
  )
  // One cycle is 2 s, and so is in the second of the first part.
  render_for_test(760)
  let count = player_parts()
  let told = [
    for i in 0..<count => {
      let id = [
        for at in 0..<player_part_id_length(i) => player_part_id_char(i, at)
      ]
      (id, player_part_cycle(i))
    }
  ]
  assert_eq(told, [([108, 111, 119], 1.0), ([0x30b5, 0x30d3], 0.0)])
  for index in [-1, count] {
    assert_eq(player_part_cycle(index), 0.0)
    assert_eq(player_part_id_length(index), 0)
    assert_eq(player_part_id_char(index, 0), 0)
  }
  assert_eq(player_part_id_char(0, 3), 0)
}
