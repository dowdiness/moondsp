///|
test "skipping to a rounded boundary plays the same hit as rendering up to it" {
  let hits = [ for i in 0..<7 => Some(i) ]
  let notes = @transport.Steps::over(hits[:], cycles=2)
  for skip in [false, true] {
    let clock = at_start(@transport.Tempo(120.0), 48000.0)
    let track = @transport.Track(notes, clock)
    clock.start()
    // The second hit falls at 192000 / 7 samples. Its first playable
    // sample is 27429, just after the exact boundary.
    if skip {
      assert_eq(clock.advance(27429U), Completed)
    } else {
      assert_eq(clock.begin_block(@transport.BlockFrames(27429)), Completed)
      assert_eq(track.begin_block(), Ready)
      assert_true(track.next_onset() is Step(index=0, ..))
      assert_true(track.next_onset() is End)
    }
    assert_eq(clock.sample(), 27429L)
    assert_eq(clock.begin_block(@transport.BlockFrames(1)), Completed)
    assert_eq(track.begin_block(), Ready)
    assert_eq(track.playhead.index(), 1)
    assert_true(track.next_onset() is Step(index=1, offset=0, payload=Some(1)))
    assert_true(track.next_onset() is End)
  }
}

///|
test "a skip at the slower tempo consumes a hit on the last skipped sample" {
  let clock = at_start(@transport.Tempo(240.0), 48000.0)
  let notes = @transport.Steps(
    [Some(0), Some(1)],
    @transport.StepRate(steps=16),
  )
  let track = @transport.Track(notes, clock)
  clock.start()
  let frame = @transport.BlockFrames(1)
  assert_eq(clock.begin_block(frame), Completed)
  assert_eq(track.begin_block(), Ready)
  assert_true(track.next_onset() is Step(index=0, ..))
  assert_true(track.next_onset() is End)
  clock.set_tempo(@transport.Tempo(120.0))
  // The first frame lasted two samples at the new tempo. The last
  // skipped sample is exactly one sixteenth from the start.
  assert_eq(clock.advance(5999U), Completed)
  assert_eq(clock.begin_block(frame), Completed)
  assert_eq(track.begin_block(), Ready)
  assert_true(track.next_onset() is End)
}

///|
test "advancing zero samples after a tempo change preserves the last sample width" {
  let clock = at_start(@transport.Tempo(120.0), 48000.0)
  let notes = @transport.Steps(
    [Some(0), Some(1)],
    @transport.StepRate(steps=16),
  )
  let track = @transport.Track(notes, clock)
  clock.start()
  assert_eq(clock.begin_block(@transport.BlockFrames(6001)), Completed)
  assert_eq(track.begin_block(), Ready)
  assert_true(track.next_onset() is Step(index=0, ..))
  assert_true(track.next_onset() is Step(index=1, offset=6000, ..))
  assert_true(track.next_onset() is End)
  clock.set_tempo(@transport.Tempo(240.0))
  assert_eq(clock.advance(0U), Completed)
  assert_eq(clock.begin_block(@transport.BlockFrames(1)), Completed)
  assert_eq(track.begin_block(), Ready)
  assert_true(track.next_onset() is End)
}

///|
test "prop: after a skip and a tempo change the next block matches absolute musical time" {
  @qc.quick_check_fn_error((values : (UInt32, UInt32, UInt32, UInt32)) => {
    let (skipped, before, after, division) = values
    let skip_tempo = 1 + (before % 1000000U).reinterpret_as_int()
    let play_tempo = 1 + (after % 1000000U).reinterpret_as_int()
    let clock = at_start(millibeats(skip_tempo), 8000.0)
    // Dense rates can put several boundaries on the first playable sample.
    let rate = @transport.StepRate(
      steps=1 + (division % 65536U).reinterpret_as_int(),
    )
    let pattern = [Some(0), None, Some(2), Some(3), None, None, Some(6)]
    let track = @transport.Track(@transport.Steps(pattern[:], rate), clock)
    let span = PlaybackSpan::{
      start: skipped.to_uint64().reinterpret_as_int64() * skip_tempo.to_int64(),
      frames: 8,
      previous_width: if skipped == 0U {
        1L
      } else {
        skip_tempo.to_int64()
      },
      sample_width: play_tempo.to_int64(),
      ticks_per_cycle: 8000L * 240000L,
    }
    clock.start()
    assert_eq(clock.advance(skipped), Completed)
    clock.set_tempo(millibeats(play_tempo))
    assert_eq(clock.begin_block(@transport.BlockFrames(span.frames)), Completed)
    span.expected_block(pattern[:], rate).check_track(track)
    true
  })
}
