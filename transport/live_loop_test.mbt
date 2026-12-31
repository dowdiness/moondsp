///|
test "edits wait for the next block and the old loop returns in time with the clock" {
  let sixteenths = @transport.StepRate(steps=16)
  let triplets = @transport.StepRate(steps=12)
  let pattern = [ for step in 0..<16 => Some(step) ]
  for split in [false, true] {
    let clock = @transport.Clock::at_start(
      @meter.Tempo(120.0),
      @meter.SampleRate(48000.0),
    )
    let steps = @transport.Steps(pattern[:], sixteenths)
    let track = @transport.Track(steps, clock)
    let begin = (frames : Int32) => {
      guard clock.next_block(@meter.BlockFrames(frames)) is Some(blk) else {
        fail("expected block")
      }
      blk
    }
    clock.start()
    let b0 = begin(61000)
    let first = track.next(b0)
    assert_true(first is Some({ index: 0, offset: 0, payload: Some(0), }))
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
    assert_eq(track.playhead.index(), 10)
    assert_eq(track.playhead.payload(), Some(10))
    assert_eq(track.playhead.length(), 16)
    assert_eq(track.playhead.step_rate(), sixteenths)
    assert_eq(track.playhead.phase(), @time.Rational(1L, 6L))
    for index in 1..<=10 {
      guard track.next(b0) is Some({ index: actual, offset, payload, }) else {
        fail("missing step")
      }
      assert_eq(offset, index * 6000)
      assert_eq(actual, index)
      assert_eq(payload, Some(index))
    }
    assert_true(track.next(b0) is None)
    // Reading the same drained block again neither replays nor publishes edits.
    assert_true(track.next(b0) is None)
    assert_eq(track.playhead.index(), 10)
    let b1 = if split {
      let mid = begin(2000)
      assert_true(track.next(mid) is None)
      begin(2000)
    } else {
      begin(4000)
    }
    guard track.next(b1) is Some({ index: 1, offset, payload: Some(101), }) else {
      fail("edit did not reach the next block")
    }
    assert_eq(offset, if split { 1000 } else { 3000 })
    assert_true(track.next(b1) is None)
    assert_eq(track.playhead.index(), 1)
    assert_eq(track.playhead.payload(), Some(101))
    assert_eq(track.playhead.length(), 7)
    assert_eq(track.playhead.step_rate(), triplets)
    assert_eq(track.playhead.phase(), @time.Rational(1L, 8L))
    // Step 11 was already hidden when the previous block published edits.
    assert_eq(steps.set_loop_length(16), Accepted)
    steps.set_step_rate(sixteenths)
    let b2 = begin(2000)
    assert_true(
      track.next(b2) is Some({ index: 11, offset: 1000, payload: Some(111), }),
    )
    assert_true(track.next(b2) is None)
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
  let sequencer = Solo(
    original,
    @meter.Tempo(120.0),
    sample_rate=@meter.SampleRate(48000.0),
  )
  let cue = sequencer.track.cue(fill)
  let frames = @meter.BlockFrames(50000)
  sequencer.clock.start()
  guard sequencer.clock.next_block(frames) is Some(b0) else {
    fail("expected b0")
  }
  assert_true(sequencer.track.next(b0) is Some({ payload: Some(1), .. }))
  cue.play()
  fill.set_step_rate(@transport.StepRate(steps=12))
  assert_true(
    sequencer.track.next(b0) is Some({ offset: 48000, payload: Some(2), .. }),
  )
  sequencer.clock.stop()
  assert_eq(fill.set_loop_length(5), Accepted)
  fill[4] = Some(5)
  assert_true(sequencer.clock.next_block(frames) is None)
  assert_true(sequencer.track.next(b0) is None)
  sequencer.clock.start()
  guard sequencer.clock.next_block(frames) is Some(b1) else {
    fail("expected b1")
  }
  for index in 0..<=6 {
    guard sequencer.track.next(b1) is Some({ index: actual, offset, payload, }) else {
      fail("missing step")
    }
    assert_eq(actual, index % 5)
    assert_eq(offset, index * 8000)
    assert_eq(payload, fill[index % 5])
  }
  assert_true(sequencer.track.next(b1) is None)
  assert_eq(sequencer.track.playhead.index(), 1)
  assert_eq(sequencer.track.playhead.phase(), @time.Rational(1L, 4L))
}

///|
test "next and next_hit advance the same reader" {
  let notes = @transport.Steps(
    [Some(5), None, None, Some(7)],
    @transport.StepRate(steps=16),
  )
  let sequencer = Solo(
    notes,
    @meter.Tempo(120.0),
    sample_rate=@meter.SampleRate(48000.0),
  )
  sequencer.clock.start()
  guard sequencer.clock.next_block(@meter.BlockFrames(24001)) is Some(block) else {
    fail("expected block")
  }
  assert_true(
    sequencer.track.next(block)
    is Some({ index: 0, offset: 0, payload: Some(5), }),
  )
  guard sequencer.track.next(block) is Some(rest) else { fail("missing rest") }
  assert_eq(rest.index, 1)
  assert_eq(rest.offset, 6000)
  assert_true(rest.payload is None)
  assert_true(
    sequencer.track.next_hit(block)
    is Some({ offset: 18000, payload: Some(7), .. }),
  )
  guard sequencer.track.next(block) is Some(hit) else { fail("missing hit") }
  assert_eq(hit.index, 0)
  assert_eq(hit.offset, 24000)
  assert_eq(hit.payload, Some(5))
  assert_true(sequencer.track.next(block) is None)
}

///|
test "all 66 sixteenths crossed at a single sample play in order" {
  let pattern = [ for step in 0..<7 => Some(step) ]
  let steps = @transport.Steps(pattern[:], @transport.StepRate(steps=16))
  let clock = @transport.Clock::at_start(
    @meter.Tempo(1000.0),
    @meter.SampleRate(1.0),
  )
  let track = @transport.Track(steps, clock)
  let sample = @meter.BlockFrames(1)
  clock.start()
  guard clock.next_block(sample) is Some(b0) else { fail("expected b0") }
  assert_true(track.next(b0) is Some({ index: 0, offset: 0, .. }))
  assert_true(track.next(b0) is None)
  guard clock.next_block(sample) is Some(b1) else { fail("expected b1") }
  for boundary in 1..<=66 {
    guard track.next(b1) is Some(step) else { fail("missing boundary") }
    assert_eq(step.index, boundary % 7)
    assert_eq(step.payload, Some(boundary % 7))
    assert_eq(step.offset, 0)
  }
  assert_true(track.next(b1) is None)
}
