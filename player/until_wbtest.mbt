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
