///|
test "edits wait for the next block and the old loop returns in time with the clock" {
  let sixteenths = @transport.StepRate(steps=16)
  let triplets = @transport.StepRate(steps=12)
  let pattern = [ for step in 0..<16 => Some(step) ]
  for split in [false, true] {
    let clock = @transport.Clock::at_start(
      @transport.Tempo(120.0),
      @transport.SampleRate(48000.0),
    )
    let steps = @transport.Steps(pattern[:], sixteenths)
    let track = @transport.Track(steps, clock)
    let begin = (frames : Int32) => {
      assert_true(
        clock.begin_block(@transport.BlockFrames(frames)) is Completed,
      )
      assert_true(track.begin_block() is Ready)
    }
    clock.start()
    begin(61000)
    let first = track.next_step()
    assert_true(first is Step(index=0, offset=0, payload=Some(0)))
    steps[1] = Some(101)
    steps[11] = Some(111)
    assert_eq(steps.set_loop_length(5), Accepted)
    steps.set_step_rate(@transport.StepRate(steps=8))
    assert_eq(steps.set_loop_length(7), Accepted)
    steps.set_step_rate(triplets)
    assert_eq(steps.set_loop_length(17), TooLong)
    assert_eq(steps[1], Some(101))
    assert_eq(steps.length(), 7)
    assert_eq(steps.step_rate(), triplets)
    assert_eq(track.begin_block(), BlockUnread)
    assert_eq(track.playhead.index(), 10)
    assert_eq(track.playhead.payload(), Some(10))
    assert_eq(track.playhead.length(), 16)
    assert_eq(track.playhead.step_rate(), sixteenths)
    assert_eq(track.playhead.phase(), @time.Rational(1L, 6L))
    for index in 1..<=10 {
      guard track.next_step() is Step(index=actual, offset~, payload~) else {
        fail("missing step")
      }
      assert_eq(offset, index * 6000)
      assert_eq(actual, index)
      assert_eq(payload, Some(index))
    }
    assert_true(track.next_step() is End)
    // A second begin on the same clock block cannot publish the edits.
    assert_eq(track.begin_block(), Ready)
    assert_true(track.next_step() is End)
    assert_eq(track.playhead.index(), 10)
    if split {
      begin(2000)
      assert_true(track.next_step() is End)
      begin(2000)
    } else {
      begin(4000)
    }
    guard track.next_step() is Step(index=1, offset~, payload=Some(101)) else {
      fail("edit did not reach the next block")
    }
    assert_eq(offset, if split { 1000 } else { 3000 })
    assert_true(track.next_step() is End)
    assert_eq(track.playhead.index(), 1)
    assert_eq(track.playhead.payload(), Some(101))
    assert_eq(track.playhead.length(), 7)
    assert_eq(track.playhead.step_rate(), triplets)
    assert_eq(track.playhead.phase(), @time.Rational(1L, 8L))
    // Step 11 was already hidden when the previous block published edits.
    assert_eq(steps.set_loop_length(16), Accepted)
    steps.set_step_rate(sixteenths)
    begin(2000)
    assert_true(
      track.next_step() is Step(index=11, offset=1000, payload=Some(111)),
    )
    assert_true(track.next_step() is End)
    assert_eq(clock.sample(), 67000L)
  }
}

///|
test "a replacement loop brings its own hits, length and subdivision on restart" {
  let original = @transport.Steps::over([Some(1), Some(2)], cycles=1)
  let fill = @transport.Steps(
    [Some(3), Some(4)],
    @transport.StepRate(steps=16),
    max_steps=5,
  )
  let sequencer = @transport.Sequencer(
    original,
    @transport.Tempo(120.0),
    sample_rate=@transport.SampleRate(48000.0),
  )
  let cue = sequencer.track.cue(fill)
  let frames = @transport.BlockFrames(50000)
  sequencer.start()
  assert_eq(sequencer.begin_block(frames), Ready)
  assert_true(sequencer.track.next_step() is Step(payload=Some(1), ..))
  cue.play()
  fill.set_step_rate(@transport.StepRate(steps=12))
  assert_eq(sequencer.begin_block(frames), BlockUnread)
  assert_true(
    sequencer.track.next_step() is Step(offset=48000, payload=Some(2), ..),
  )
  sequencer.stop()
  assert_eq(fill.set_loop_length(5), Accepted)
  fill[4] = Some(5)
  assert_eq(sequencer.begin_block(frames), Ready)
  assert_true(sequencer.track.borrow_next_step() is None)
  sequencer.start()
  assert_eq(sequencer.begin_block(frames), Ready)
  assert_eq(sequencer.track.playhead.index(), 1)
  assert_eq(sequencer.track.playhead.phase(), @time.Rational(1L, 4L))
  for index in 0..<=6 {
    guard sequencer.track.next_step() is Step(index=actual, offset~, payload~) else {
      fail("missing step")
    }
    assert_eq(actual, index % 5)
    assert_eq(offset, index * 8000)
    assert_eq(payload, fill[index % 5])
  }
  assert_true(sequencer.track.next_step() is End)
}

///|
test "a borrowed rest, a hit and a retained step all advance the same reader" {
  let notes = @transport.Steps(
    [Some(5), None, None, Some(7)],
    @transport.StepRate(steps=16),
  )
  let sequencer = @transport.Sequencer(
    notes,
    @transport.Tempo(120.0),
    sample_rate=@transport.SampleRate(48000.0),
  )
  sequencer.start()
  assert_eq(sequencer.begin_block(@transport.BlockFrames(24001)), Ready)
  let saved = sequencer.track.next_step()
  guard sequencer.track.borrow_next_step() is Some(rest) else {
    fail("missing rest")
  }
  assert_eq(rest.index, 1)
  assert_eq(rest.offset, 6000)
  assert_true(rest.payload is None)
  assert_true(
    sequencer.track.next_onset() is Step(offset=18000, payload=Some(7), ..),
  )
  guard sequencer.track.borrow_next_step() is Some(hit) else {
    fail("missing hit")
  }
  assert_eq(hit.index, 0)
  assert_eq(hit.offset, 24000)
  assert_eq(hit.payload, Some(5))
  assert_true(sequencer.track.borrow_next_step() is None)
  assert_true(saved is Step(index=0, offset=0, payload=Some(5)))
}

///|
test "all 66 sixteenths crossed at a single sample play in order" {
  let pattern = [ for step in 0..<7 => Some(step) ]
  let steps = @transport.Steps(pattern[:], @transport.StepRate(steps=16))
  let clock = @transport.Clock::at_start(
    @transport.Tempo(1000.0),
    @transport.SampleRate(1.0),
  )
  let track = @transport.Track(steps, clock)
  let sample = @transport.BlockFrames(1)
  clock.start()
  assert_true(clock.begin_block(sample) is Completed)
  assert_eq(track.begin_block(), Ready)
  assert_true(track.next_step() is Step(index=0, offset=0, ..))
  assert_true(track.next_step() is End)
  assert_true(clock.begin_block(sample) is Completed)
  assert_eq(track.begin_block(), Ready)
  for boundary in 1..<=66 {
    guard track.borrow_next_step() is Some(step) else {
      fail("missing boundary")
    }
    assert_eq(step.index, boundary % 7)
    assert_eq(step.payload, Some(boundary % 7))
    assert_eq(step.offset, 0)
  }
  assert_true(track.borrow_next_step() is None)
}
