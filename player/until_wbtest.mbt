///|
/// The frames at which notes started, and all that was heard, in blocks of these sizes.
fn heard(
  player : Player,
  blocks : ArrayView[Int32],
  frames : Int32,
) -> (Array[Int64], Array[Float]) raise {
  let starts = []
  let sound = []
  player.observe_onsets(Some((at, _) => starts.push(at)))
  for at = 0, i = 0; at < frames; {
    let size = blocks[i % blocks.length()].min(frames - at)
    assert_true(player.process(up_to=size) is None)
    sound.append(player.output().left)
    continue at + size, i + 1
  }
  player.observe_onsets(None)
  (starts, sound)
}

///|
test "no note starts from the end on, however the blocks fall" {
  // At 1000 bpm a cycle is 11520 frames, so these start at 0, 1440, 2880, ...
  let source = "bpm(1000); note(\"60*8\").s(\"pluck\").release(0.2)"
  for
    (until, count) in [
      (0L, 0),
      (1L, 1),
      (1440L, 1),
      (1441L, 2),
      (2000L, 2),
      (2880L, 2),
    ] {
    let mut first : Array[Float]? = None
    for blocks in ([[128], [37, 128, 5], [1, 127]] : Array[Array[Int32]]) {
      let player = test_player(block_size=128)
      tracked(player, source).start(until~)
      let (starts, sound) = heard(player, blocks, 5000)
      assert_eq(starts, [ for i in 0..<count => i.to_int64() * 1440L ])
      assert_eq(player.state(), Ended)
      assert_eq(player.sample_position(), until.to_double())
      assert_eq(player.cycle_position(), until.to_double() / 11520.0)
      if count > 0 {
        // What sounds rings out.
        let end = until.to_int()
        assert_true(sound[end:end + 200].iter().any(x => x != 0.0))
      }
      match first {
        Some(first) => assert_true(sound == first)
        None => first = Some(sound)
      }
    }
  }
}

///|
test "the end is that of a performance, not of a score" {
  let source = "bpm(1000); note(\"60*8\").s(\"pluck\")"
  let player = test_player(block_size=128)
  tracked(player, source).start(until=2000L)
  ignore(heard(player, [128], 1000))
  // A score that takes over ends there too.
  tracked(player, "bpm(1000); note(\"72*8\").s(\"pluck\")").replace()
  assert_eq(heard(player, [128], 3000).0, [1440L])
  assert_eq(player.state(), Ended)
  // Played again, it has no end.
  player.play()
  assert_eq(heard(player, [128], 3000).0, [0L, 1440L, 2880L])
  assert_eq(player.state(), Playing)
}

///|
test "a song that is over before that ends where it always does" {
  let player = test_player(block_size=128)
  let source = "song(bpm(1000), section(\"a\", 1/8, note(\"60\")), part(\"p\", \"a\"))"
  tracked(player, source).start(until=5000L)
  ignore(heard(player, [128], 6000))
  assert_eq(player.state(), Ended)
  assert_eq(player.sample_position(), 1440.0)
}

///|
test "the end that comes first is told, also when one block has both" {
  // The song is over at 1440.
  let source = "song(bpm(1000), section(\"a\", 1/8, note(\"60\")), part(\"p\", \"a\"))"
  for (until, end) in [(1420L, 1420.0), (1440L, 1440.0), (1450L, 1440.0)] {
    for size in [128, 16] {
      let player = test_player(block_size=128)
      tracked(player, source).start(until~)
      ignore(heard(player, [size], 1536))
      assert_eq(player.sample_position(), end)
      assert_eq(player.cycle_position(), end / 11520.0)
    }
  }
}

///|
test "a performance that starts at its end is over at once" {
  let source = "bpm(1000); note(\"60*8\").s(\"pluck\")"
  let player = test_player(block_size=128)
  let cue = tracked(player, source)
  for until in [0L, -1L] {
    cue.start(until~)
    assert_eq(player.state(), Ended)
    assert_eq(player.sample_position(), 0.0)
    cue.replace()
    assert_eq(player.state(), Ended)
    player.play()
    assert_eq(heard(player, [128], 128).0, [0L])
  }
}

///|
test "an end before the place to start at is told as it was given" {
  let song = @mini.compile("bpm(1000); note(\"60*8\").s(\"pluck\")")
  let player = test_player(block_size=128)
  ignore(player.compile(song).start_at(96000L, until=5000L))
  assert_eq(player.state(), Ended)
  assert_eq(player.sample_position(), 5000.0)
  assert_eq(heard(player, [128], 3000).0, [])
}

///|
test "a cue received as words replays the full lead when seeking" {
  let source = "note(\"60*8\").s(\"pluck\").room(0.2)"
  let player = test_player(block_size=128)
  let cue = tracked(player, source)
  cue.start()
  let (_, whole) = heard(player, [128], 16384)
  let received = player.cue_from_words(cue.words())
  let lead = received.start_at(8192L)
  assert_eq(lead.frames, 8192L)
  assert_eq(heard(player, [128], 8192).1[:], whole[8192:])
}
