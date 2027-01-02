///|
/// The parts that `player` plays, as in `verse 5`.
fn parts_of(player : Player) -> Array[String] {
  player.playing_parts().map(part => "\{part.id} \{part.cycle}")
}

///|
/// Play on to a position. A cycle is 11,520 frames at 1000 bpm, so a hundredth of one is not
/// a whole block.
fn play_to(player : Player, cycles : Double) -> Unit raise {
  let frames = (cycles * 11520.0 - player.sample_position()).to_int()
  for at = 0; at < frames; at = at + 128 {
    assert_true(player.process(up_to=(frames - at).min(128)) is None)
  }
}

///|
test "a part tells the cycle that it is in, from 0" {
  let player = test_player(block_size=128)
  let song = "song(bpm(1000), section(\"a\", 8, note(\"60\")), section(\"b\", 6, note(\"62\")), part(\"p\", \"a\"), part(\"verse-2\", \"b\"))"
  let cue = tracked(player, song)
  assert_eq(parts_of(player), [])
  cue.replace()
  assert_eq(player.state(), Ready)
  assert_eq(parts_of(player), [])
  cue.start()
  assert_eq(parts_of(player), ["p 0"])
  play_to(player, 7.99)
  assert_eq(parts_of(player), ["p 7"])
  play_to(player, 8.0)
  assert_eq(parts_of(player), ["verse-2 0"])
  play_to(player, 13.4)
  assert_eq(parts_of(player), ["verse-2 5"])
  player.pause()
  assert_eq(parts_of(player), ["verse-2 5"])
  player.play()
  play_to(player, 14.1)
  assert_eq(player.state(), Ended)
  assert_eq(parts_of(player), [])
  cue.start()
  assert_eq(parts_of(player), ["p 0"])
}

///|
test "parts that overlap each tell their own cycle, and a gap tells none" {
  let player = test_player(block_size=128)
  tracked(
    player, "song(bpm(1000), section(\"a\", 4, note(\"60\")), section(\"b\", 3, note(\"62\")), part(\"low\", \"a\"), part(\"high\", \"b\", 5/2), part(\"end\", \"a\", 7))",
  ).start()
  play_to(player, 2.4)
  assert_eq(parts_of(player), ["low 2"])
  play_to(player, 3.6)
  assert_eq(parts_of(player), ["low 3", "high 1"])
  play_to(player, 5.0)
  assert_eq(parts_of(player), ["high 2"])
  play_to(player, 6.0)
  assert_eq(parts_of(player), [])
  play_to(player, 7.5)
  assert_eq(parts_of(player), ["end 0"])
}

///|
test "a later pass of a song that repeats counts as the first, at any tempo" {
  let player = test_player(block_size=128)
  let song = bpm => {
    "song(bpm(\{bpm}), section(\"a\", 5/2, note(\"60\")), section(\"b\", 2, note(\"62\")), part(\"p\", \"a\"), part(\"q\", \"b\")).repeat()"
  }
  tracked(player, song(1000)).start()
  play_to(player, 4.5)
  assert_eq(parts_of(player), ["p 0"])
  // A pass has 4.5 cycles, so this is 4.2 in the third.
  play_to(player, 13.2)
  assert_eq(parts_of(player), ["q 1"])
  tracked(player, song(500)).replace()
  // A cycle is twice as long now: 14.2 is 0.7 in the fourth.
  play_to(player, 15.2)
  assert_eq(parts_of(player), ["p 0"])
  assert_true((player.cycle_position() - 14.2).abs() < 0.001)
}

///|
test "a pattern has no parts" {
  let player = test_player(block_size=128)
  tracked(player, "note(\"60\")").start()
  play_to(player, 1.0)
  assert_eq(parts_of(player), [])
}

///|
test "the cycle that is told is the one that loopCycle repeats" {
  let player = test_player(block_size=128)
  let song = pattern => {
    "song(bpm(1000), section(\"a\", 8, note(\"40\")), section(\"b\", 8, \{pattern}), part(\"p\", \"a\"), part(\"q\", \"b\"))"
  }
  let melody = "note(\"60 61 62 63 64 65 66 67\").slow(8)"
  let pitches = []
  player.observe_onsets(Some((_, onset) => pitches.push(onset.pitch())))
  tracked(player, song(melody)).start()
  play_to(player, 13.1)
  let heard_last = pitches[pitches.length() - 1]
  guard player.playing_parts() is [{ cycle, .. }] else { fail("one part") }
  assert_eq(cycle, 5L)
  pitches.clear()
  tracked(player, song("\{melody}.loopCycle(\{cycle})")).start()
  play_to(player, 9.1)
  assert_eq(pitches[pitches.length() - 1], heard_last)
}

///|
test "a part is told as the song writes it" {
  let player = test_player(block_size=128)
  for name in ["verse 2", "v.1", "café", "サビ", "🎹", "a.e9.b"] {
    tracked(
      player,
      "song(bpm(1000), section(\"a\", 1, note(\"60\")), part(\"\{name}\", \"a\"))",
    ).start()
    assert_eq(parts_of(player), ["\{name} 0"])
  }
}
