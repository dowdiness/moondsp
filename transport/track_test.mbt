///|
test "two tracks can start independent blocks from the same editable steps" {
  let clock = @transport.Clock::at_start(
    @meter.Tempo(120.0),
    @meter.SampleRate(48000.0),
  )
  let notes = @transport.Steps(
    [Some(1), Some(2), Some(3)],
    @transport.StepRate(steps=16),
  )
  let lead = @transport.Track(notes, clock)
  let echo = @transport.Track(notes, clock)
  clock.start()
  guard clock.next_block(@meter.BlockFrames(12001)) is Some(block) else {
    fail("expected block")
  }
  assert_true(lead.next(block) is Some({ payload: Some(1), .. }))
  notes[1] = Some(99)
  assert_eq(notes.set_loop_length(2), Accepted)
  notes.set_step_rate(@transport.StepRate(steps=12))
  assert_true(echo.next(block) is Some({ payload: Some(1), .. }))
  let reply = echo.next(block)
  assert_true(reply is Some({ index: 1, offset: 8000, payload: Some(99), }))
  assert_true(echo.next(block) is None)
  assert_true(
    lead.next(block) is Some({ index: 1, offset: 6000, payload: Some(2), }),
  )
  assert_true(lead.next(block) is Some({ payload: Some(3), .. }))
  assert_true(lead.next(block) is None)
}

///|
test "a cue changes only its own track, at the next fresh block" {
  let clock = @transport.Clock::at_start(
    @meter.Tempo(120.0),
    @meter.SampleRate(48000.0),
  )
  let rate = @transport.StepRate(steps=16)
  let verse = @transport.Steps([Some(1), Some(2), Some(3)], rate)
  let fill = @transport.Steps(
    [Some(5), Some(6), Some(7), Some(8), Some(9)],
    rate,
  )
  let drums = @transport.Track(verse, clock)
  let bass = @transport.Track(verse, clock)
  let drum_fill = drums.cue(fill)
  let beat = @meter.BlockFrames(6000)
  clock.start()
  let block = (drum_hit : Int32, bass_hit : Int32) => {
    guard clock.next_block(beat) is Some(blk) else { fail("expected block") }
    guard drums.next_hit(blk) is Some({ payload: Some(actual), .. }) else {
      fail("missing hit")
    }
    assert_eq(actual, drum_hit)
    guard bass.next_hit(blk) is Some({ payload: Some(actual), .. }) else {
      fail("missing hit")
    }
    assert_eq(actual, bass_hit)
    assert_true(drums.next_hit(blk) is None)
    assert_true(bass.next_hit(blk) is None)
    blk
  }
  let b0 = block(1, 1)
  drum_fill.play()
  fill[1] = Some(60)
  // Re-reading the drained block neither replays nor publishes the cue.
  assert_true(drums.next(b0) is None)
  assert_eq(drums.playhead.payload(), Some(2))
  ignore(block(60, 2))
  assert_eq(drums.playhead.length(), 5)
  assert_eq(bass.playhead.length(), 3)
  // While the fill plays, the other track sees every revision of the verse.
  for i in 0..<9 {
    verse[i % 3] = Some(100 + i)
    let tick = i + 2
    ignore(block(fill[tick % 5].unwrap(), verse[tick % 3].unwrap()))
  }
  drums.main.play()
  ignore(block(108, 108))
  assert_eq(drums.playhead.payload(), Some(106))
  assert_eq(drums.playhead.length(), 3)
  // Only the last selection before the next block matters.
  drum_fill.play()
  drums.main.play()
  ignore(block(106, 106))
}

///|
test "prop: independent snapshots catch up to arbitrary bursts of edits" {
  @qc.quick_check_fn_error((values : (UInt32, Array[(UInt32, UInt32)])) => {
    let (size, changes) = values
    let count = 1 + (size % 31U).reinterpret_as_int()
    let pattern = [ for i in 0..<count => Some(i) ]
    let steps = @transport.Steps::over(pattern[:], cycles=1)
    let rate = @meter.SampleRate(100.0)
    let tempo = @meter.Tempo(120.0)
    let a = @transport.Sequencer(steps, tempo, sample_rate=rate)
    let b = @transport.Sequencer(steps, tempo, sample_rate=rate)
    let bar = @meter.BlockFrames(200)
    a.start()
    b.start()
    let check = (player : @transport.Sequencer[Int32]) => {
      guard player.next_block(bar) is Some(blk) else { fail("expected block") }
      for i, expected in pattern {
        guard player.track.next(blk) is Some({ index, payload, .. }) else {
          fail("missing step")
        }
        assert_eq(index, i)
        assert_eq(payload, expected)
      }
      assert_true(player.track.next(blk) is None)
    }
    for (start, burst) in [(0U, 0U), (4U, 3U), (7U, 59U), ..changes] {
      let index = (start % count.reinterpret_as_uint()).reinterpret_as_int()
      let writes = (burst % 63U).reinterpret_as_int()
      for i in 0..<writes {
        let slot = (index + i * 3) % count
        let hit = if i % 4 == 0 { None } else { Some(i * 10 + index) }
        steps[slot] = hit
        pattern[slot] = hit
      }
      if start % 2U == 0U {
        check(a)
      } else {
        check(b)
      }
    }
    check(a)
    check(b)
    true
  })
}
