///|
test "seven steps spread over a bar play as septuplets" {
  let hi_hat = [ for step in 0..<7 => Some(step) ]
  let sequencer = @transport.Sequencer(
    @transport.Steps::over(hi_hat[:], cycles=1),
    @meter.Tempo(120.0),
    sample_rate=@meter.SampleRate(48000.0),
  )
  sequencer.start()
  assert_eq(played(sequencer, [127, 1024], 96001L), [
    (0L, 0),
    (13715L, 1),
    (27429L, 2),
    (41143L, 3),
    (54858L, 4),
    (68572L, 5),
    (82286L, 6),
    (96000L, 0),
  ])
}

///|
test "two cycles of drum steps play at the transport tempo under different block partitions" {
  let table = [Some("bd"), None, None, None, Some("sd"), None, None, None]
  let expected = [(0L, "bd"), (96000L, "sd"), (192000L, "bd")]
  for partition in [[256], [127, 1024, 17]] {
    let sequencer = @transport.Sequencer(
      @transport.Steps::over(table[:], cycles=2),
      @meter.Tempo(120.0),
      sample_rate=@meter.SampleRate(48000.0),
    )
    sequencer.start()
    assert_eq(played(sequencer, partition, 192001L), expected)
  }
}

///|
test "tempo changes preserve the phase of a running two-cycle grid" {
  let table = [ for step in 0..<8 => Some(step) ]
  let sequencer = @transport.Sequencer(
    @transport.Steps::over(table[:], cycles=2),
    @meter.Tempo(120.0),
    sample_rate=@meter.SampleRate(48000.0),
  )
  sequencer.start()
  // At 108000 the playhead is halfway through step 4. Halving the tempo
  // leaves half of a new 48000-sample step before step 5.
  assert_eq(
    played(sequencer, [127, 4096], 300000L, changes=[
      (108000L, SetTempo(@meter.Tempo(60.0))),
    ]),
    [
      (0L, 0),
      (24000L, 1),
      (48000L, 2),
      (72000L, 3),
      (96000L, 4),
      (132000L, 5),
      (180000L, 6),
      (228000L, 7),
      (276000L, 0),
    ],
  )
  assert_eq(sequencer.track.playhead.index(), 0)
  assert_eq(sequencer.track.playhead.phase(), @time.Rational(1L, 2L))
}

///|
test "a new pattern starts at the current clock position in the next block" {
  let old = [Some(0), Some(1), Some(2), Some(3)]
  let replacement = [ for step in 0..<8 => Some(10 + step) ]
  let sequencer = @transport.Sequencer(
    @transport.Steps::over(old[:], cycles=1),
    @meter.Tempo(120.0),
    sample_rate=@meter.SampleRate(48000.0),
  )
  let fill = sequencer.track.cue(
    @transport.Steps::over(replacement[:], cycles=2),
  )
  sequencer.start()
  advance_to(sequencer, [1024], 118000L)
  guard sequencer.next_block(@meter.BlockFrames(4000)) is Some(b0) else {
    fail("expected b0")
  }
  assert_true(
    sequencer.track.next_hit(b0) is Some({ offset: 2000, payload: Some(1), .. }),
  )
  fill.play()
  assert_eq(sequencer.track.playhead.index(), 1)
  assert_true(sequencer.track.next_hit(b0) is None)
  guard sequencer.next_block(@meter.BlockFrames(2000)) is Some(b1) else {
    fail("expected b1")
  }
  assert_true(sequencer.track.next_hit(b1) is None)
  assert_eq(sequencer.track.playhead.index(), 5)
  assert_eq(sequencer.track.playhead.phase(), @time.Rational(1L, 6L))
  // Playback is now at frame 124000. The next step is at 144000, not at the
  // start of the replacement block or one step after the swap.
  assert_eq(played(sequencer, [127], 20001L), [(20000L, 16)])
}

///|
test "a pattern can span bars without landing on each bar line" {
  let table = [ for i in 0..<7 => Some(i) ]
  let steps = @transport.Steps::over(table[:], cycles=2)
  assert_eq(steps.step_rate(), @transport.StepRate(steps=7, cycles=2))
  let sequencer = @transport.Sequencer(
    steps,
    @meter.Tempo(120.0),
    sample_rate=@meter.SampleRate(48000.0),
  )
  sequencer.start()
  assert_eq(played(sequencer, [127, 1024], 192001L), [
    (0L, 0),
    (27429L, 1),
    (54858L, 2),
    (82286L, 3),
    (109715L, 4),
    (137143L, 5),
    (164572L, 6),
    (192000L, 0),
  ])
  for cycles in [0, -1, 10000] {
    expect_layout_error(InvalidRate(7, cycles), () => {
      ignore(@transport.Steps::over(table[:], cycles~))
    })
  }
}

///|
test "a long loop reaches its exact high step at the maximum sample rate" {
  // At 384 kHz and 1000 BPM one cycle takes 92160 samples. Advance to
  // cycle 12000 and half a cycle: step 48002 in a four-steps-per-cycle grid.
  let table = [ for i in 0..<65536 => if i == 48002 { Some(i) } else { None } ]
  let clock = @transport.Clock::at_start(
    @meter.Tempo(1000.0),
    @meter.SampleRate(384000.0),
  )
  let track = @transport.Track(
    @transport.Steps::over(table[:], cycles=16384),
    clock,
  )
  clock.start()
  assert_true(clock.advance(1105966080U) is Completed)
  guard clock.next_block(@meter.BlockFrames(1)) is Some(block) else {
    fail("expected block")
  }
  assert_true(
    track.next_hit(block) is Some({ offset: 0, payload: Some(48002), .. }),
  )
  assert_eq(track.playhead.index(), 48002)
  assert_true(track.next_hit(block) is None)
}
