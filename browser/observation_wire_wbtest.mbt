///|
/// Restart the player on the tracked draft `text`.
fn restart_tracked_for_test(text : String) -> Unit raise {
  guard @mini.Draft(text).prepare_playback() is Ok(input) else {
    fail("expected tracked input")
  }
  assert_eq(submit_wire_for_test(input.encode_wire(), restart=true), 0)
}

///|
test "onset rows keep the newest 256 onsets and count the ones they drop" {
  assert_true(player_init_for_test())
  restart_tracked_for_test("bpm(240); stack(note(\"60*32\"), s(\"bass\"))")
  assert_true(player_play())
  // Off at first: block 0's two onsets are not recorded.
  render_for_test(1)
  assert_eq(player_onset_count(), 0)
  player_onset_enable(1)
  // A cycle is 375 blocks with 33 onsets. Blocks 1 to 3375 dispatch the rest
  // of cycle 0 (31), cycles 1 to 8 (264) and the start of cycle 9 (2).
  render_for_test(375 * 9)
  assert_eq(player_onset_count(), 256)
  assert_eq(player_onset_dropped(), 41.0)
  let mut roots = 0
  for index in 0..<256 {
    if index > 0 {
      assert_true(
        player_onset_field(index, 0) >= player_onset_field(index - 1, 0),
      )
    }
    assert_true(player_onset_field(index, 1) > 0.0)
    assert_true(player_onset_field(index, 2) > 0.0)
    // A frame is a serial with a local start; no frame is serial 0, start -1.
    let frame = player_onset_field(index, 3)
    let start = player_onset_field(index, 4)
    assert_true(
      (frame == 0.0 && start == -1.0) || (frame > 0.0 && start >= 0.0),
    )
    // A sound written by name alone plays at its root.
    let pitch = player_onset_field(index, 5)
    if pitch == 36.0 {
      roots += 1
    } else {
      assert_eq(pitch, 60.0)
    }
    // No binding path: nothing after the count.
    assert_eq(player_onset_field(index, 6), 0.0)
    assert_eq(player_onset_field(index, 7), 0.0)
  }
  assert_eq(roots, 8)
  assert_eq(player_onset_field(256, 0), 0.0)
  assert_eq(player_onset_field(-1, 0), 0.0)
  assert_eq(player_onset_field(0, 103), 0.0)
  player_onset_clear()
  assert_eq(player_onset_count(), 0)
  assert_eq(player_onset_dropped(), 0.0)
  player_onset_enable(0)
  render_for_test(375)
  assert_eq(player_onset_count(), 0)
}

///|
test "chord tones that follow one signal give one signal row per block" {
  assert_true(player_init_for_test())
  restart_tracked_for_test(
    "bpm(240); stack(note(\"60\"), note(\"64\")).pan(sine)",
  )
  assert_true(player_play())
  player_signal_enable(1)
  // Block 0 starts both tones; blocks 1 to 39 each give one row for both.
  render_for_test(40)
  assert_eq(player_signal_count(), 39)
  for index in 0..<39 {
    assert_eq(player_signal_field(index, 0), (128 * (index + 1)).to_double())
    assert_true(player_signal_field(index, 1) > 0.0)
    assert_true(player_signal_field(index, 2) > 0.0)
    // Material time is playback time here: the pattern starts at 0, at rate 1.
    assert_eq(
      player_signal_field(index, 3),
      (128 * (index + 1)).to_double() / 48000.0,
    )
    // sine sweeps 0..1.
    let value = player_signal_field(index, 4)
    assert_true(value >= 0.0 && value <= 1.0)
  }
  assert_eq(player_signal_field(39, 0), 0.0)
  assert_eq(player_signal_field(0, 5), 0.0)
  assert_eq(player_signal_dropped(), 0.0)
  player_signal_clear()
  assert_eq(player_signal_count(), 0)
}

///|
test "signal rows merge only one signal at one material time in one block" {
  signal_wire.reset()
  let atom = (epoch : Int64) => {
    @identity.SourceAtomId::SourceAtomId(
      @identity.SourceEpoch::SourceEpoch(epoch),
      7L,
    )
  }
  record_signal(128L, atom(3L), 0.5, 0.25)
  // The same signal at the same material time in the same block: merged.
  record_signal(128L, atom(3L), 0.5, 0.25)
  // Same serial, another epoch: another signal.
  record_signal(128L, atom(4L), 0.5, 0.25)
  // Same signal, another material time: a voice of other material.
  record_signal(128L, atom(3L), 1.5, 0.75)
  // The next block reports it again.
  record_signal(256L, atom(3L), 0.5, 0.25)
  let rows = Array::makei(signal_wire.count, index => {
    (signal_field(index, 0), signal_field(index, 1), signal_field(index, 3))
  })
  assert_eq(rows, [
    (128.0, 3.0, 0.5),
    (128.0, 4.0, 0.5),
    (128.0, 3.0, 1.5),
    (256.0, 3.0, 0.5),
  ])
  signal_wire.reset()
}

///|
#derive(Debug)
priv struct WireFlag(Int32)

///|
impl @cqc.Arbitrary for WireFlag with fn arbitrary(size, rs) {
  @cqc.frequency([(1, @cqc.pure(0)), (3, @cqc.spawn())])
  .map(v => WireFlag(v))
  .run(size, rs)
}

///|
impl @cqc.Shrink for WireFlag with fn shrink(self) {
  @cqc.Shrink::shrink(self.0).map(v => WireFlag(v))
}

///|
test "player_onset_enable and player_signal_enable treat any nonzero Int as enabled" {
  assert_true(player_init_for_test())
  restart_tracked_for_test(
    "bpm(240); stack(note(\"60*32\"), s(\"bd\")).pan(sine)",
  )
  assert_true(player_play())
  @cqc.check(
    (input : (WireFlag, WireFlag)) => {
      let (onset_flag, signal_flag) = (input.0.0, input.1.0)
      player_onset_enable(onset_flag)
      player_signal_enable(signal_flag)
      player_onset_clear()
      player_signal_clear()
      render_for_test(16)
      if onset_flag == 0 {
        assert_eq(player_onset_count(), 0)
      } else {
        assert_true(player_onset_count() > 0)
      }
      if signal_flag == 0 {
        assert_eq(player_signal_count(), 0)
      } else {
        assert_true(player_signal_count() > 0)
      }
      // Explicitly verify 0 disables both wires after any nonzero flag.
      player_onset_enable(0)
      player_signal_enable(0)
      player_onset_clear()
      player_signal_clear()
      render_for_test(16)
      assert_eq(player_onset_count(), 0)
      assert_eq(player_signal_count(), 0)
      true
    },
    observe=input => {
      [
        @cqc.classify(input.0.0 == 0, "onset disabled"),
        @cqc.classify(input.1.0 == 0, "signal disabled"),
      ]
    },
    count=40,
  )
}
