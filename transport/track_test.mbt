///|
test "two tracks can start independent blocks from the same editable steps" {
  let clock = @transport.Clock::at_start(
    @transport.Tempo(120.0),
    @transport.SampleRate(48000.0),
  )
  let notes = @transport.Steps(
    [Some(1), Some(2), Some(3)],
    @transport.StepRate(steps=16),
  )
  let lead = @transport.Track(notes, clock)
  let echo = @transport.Track(notes, clock)
  clock.start()
  assert_eq(clock.begin_block(@transport.BlockFrames(12001)), Completed)
  assert_eq(lead.begin_block(), Ready)
  assert_true(lead.next_step() is Step(payload=Some(1), ..))
  notes[1] = Some(99)
  assert_eq(notes.set_loop_length(2), Accepted)
  notes.set_step_rate(@transport.StepRate(steps=12))
  assert_eq(echo.begin_block(), Ready)
  assert_true(echo.next_step() is Step(payload=Some(1), ..))
  let reply = echo.next_step()
  assert_true(reply is Step(index=1, offset=8000, payload=Some(99)))
  assert_true(echo.next_step() is End)
  assert_true(lead.next_step() is Step(index=1, offset=6000, payload=Some(2)))
  assert_true(lead.next_step() is Step(payload=Some(3), ..))
  assert_true(lead.next_step() is End)
}

///|
test "a cue changes only its own track, at the next fresh block" {
  let clock = @transport.Clock::at_start(
    @transport.Tempo(120.0),
    @transport.SampleRate(48000.0),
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
  let beat = @transport.BlockFrames(6000)
  clock.start()
  let block = (drum_hit : Int32, bass_hit : Int32) => {
    assert_eq(clock.begin_block(beat), Completed)
    assert_eq(drums.begin_block(), Ready)
    assert_eq(bass.begin_block(), Ready)
    guard drums.next_onset() is Step(payload=Some(actual), ..) else {
      fail("missing hit")
    }
    assert_eq(actual, drum_hit)
    guard bass.next_onset() is Step(payload=Some(actual), ..) else {
      fail("missing hit")
    }
    assert_eq(actual, bass_hit)
    assert_true(drums.next_onset() is End)
    assert_true(bass.next_onset() is End)
  }
  block(1, 1)
  drum_fill.play()
  fill[1] = Some(60)
  assert_eq(drums.begin_block(), Ready)
  assert_true(drums.next_step() is End)
  assert_eq(drums.playhead.payload(), Some(2))
  block(60, 2)
  assert_eq(drums.playhead.length(), 5)
  assert_eq(bass.playhead.length(), 3)
  // While the fill plays, the other track sees every revision of the verse.
  for i in 0..<9 {
    verse[i % 3] = Some(100 + i)
    let tick = i + 2
    block(fill[tick % 5].unwrap(), verse[tick % 3].unwrap())
  }
  drums.main.play()
  block(108, 108)
  assert_eq(drums.playhead.payload(), Some(106))
  assert_eq(drums.playhead.length(), 3)
  // Only the last selection before the next block matters.
  drum_fill.play()
  drums.main.play()
  block(106, 106)
}

///|
test "prop: independent snapshots catch up to arbitrary bursts of edits" {
  @qc.quick_check_fn_error((values : (UInt32, Array[(UInt32, UInt32)])) => {
    let (size, changes) = values
    let count = 1 + (size % 31U).reinterpret_as_int()
    let pattern = [ for i in 0..<count => Some(i) ]
    let steps = @transport.Steps::over(pattern[:], cycles=1)
    let rate = @transport.SampleRate(100.0)
    let tempo = @transport.Tempo(120.0)
    let a = @transport.Sequencer(steps, tempo, sample_rate=rate)
    let b = @transport.Sequencer(steps, tempo, sample_rate=rate)
    let bar = @transport.BlockFrames(200)
    a.start()
    b.start()
    let check = (player : @transport.Sequencer[Int32]) => {
      assert_eq(player.begin_block(bar), Ready)
      for i, expected in pattern {
        guard player.track.next_step() is Step(index~, payload~, ..) else {
          fail("missing step")
        }
        assert_eq(index, i)
        assert_eq(payload, expected)
      }
      assert_true(player.track.next_step() is End)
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
