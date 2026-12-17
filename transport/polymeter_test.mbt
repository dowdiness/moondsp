///|
test "the kick starts its second bar on the third hi-hat step" {
  let sixteenths = @transport.StepRate(steps=16)
  let kick_pattern = [
    for step in 0..<16 => if step % 4 == 0 { Some("kick") } else { None }
  ]
  let hi_hat_pattern = [
    Some("closed"),
    None,
    Some("closed"),
    None,
    Some("open"),
    None,
    None,
  ]
  for block_size in [127, 6000, 65536] {
    let clock = @transport.Clock::at_start(
      @transport.Tempo(120.0),
      @transport.SampleRate(48000.0),
    )
    let kick = @transport.Track(
      @transport.Steps(kick_pattern[:], sixteenths),
      clock,
    )
    let hi_hat = @transport.Track(
      @transport.Steps(hi_hat_pattern[:], sixteenths),
      clock,
    )
    clock.start()
    let mut elapsed = 0
    while clock.sample() < 672001L {
      let start = clock.sample()
      let frames = block_size.min((672001L - start).to_int())
      assert_true(
        clock.begin_block(@transport.BlockFrames(frames)) is Completed,
      )
      assert_true(kick.begin_block() is Ready)
      assert_true(hi_hat.begin_block() is Ready)
      while kick.next_step() is Step(index~, offset~, payload~) {
        guard hi_hat.next_step()
          is Step(index=hat_index, offset=hat_offset, payload=hat) else {
          fail("missing hi-hat boundary")
        }
        assert_eq(hat_offset, offset)
        assert_eq(start + offset.to_int64(), elapsed.to_int64() * 6000L)
        assert_eq(index, elapsed % 16)
        assert_eq(hat_index, elapsed % 7)
        assert_eq(payload, kick_pattern[index])
        assert_eq(hat, hi_hat_pattern[hat_index])
        assert_eq(index == 0 && hat_index == 0, elapsed == 0 || elapsed == 112)
        elapsed += 1
      }
      assert_true(hi_hat.next_step() is End)
      assert_eq(kick.playhead.phase(), hi_hat.playhead.phase())
    }
    assert_eq(elapsed, 113)
  }
}

///|
test "dotted eighths, two-bar pulses and triplets wrap independently of the bar" {
  for
    (rate, spacing) in [
      (@transport.StepRate(steps=16, cycles=3), 18000L),
      (@transport.StepRate(steps=1, cycles=2), 192000L),
      (@transport.StepRate(steps=12), 8000L),
    ] {
    let layout = @transport.StepLayout(loop_length=5, step_rate=rate)
    let sequencer = @transport.Sequencer(
      @transport.Steps::generate(layout, step => Some(step)),
      @transport.Tempo(120.0),
      sample_rate=@transport.SampleRate(48000.0),
    )
    sequencer.start()
    let trace = played(sequencer, [1, 4096, 65536], 7L * spacing + spacing / 2L)
    assert_eq(
      trace,
      [
        for step in 0..<8 => (step.to_int64() * spacing, step % 5)
      ],
    )
    assert_eq(sequencer.track.playhead.index(), 2)
    assert_eq(sequencer.track.playhead.phase(), @time.Rational(1L, 2L))
  }
}

///|
test "an aligned layout keeps the rate per cycle and counts the whole loop" {
  let two_bars = @transport.StepLayout::per_cycle(steps_per_cycle=8, cycles=2)
  assert_eq(
    two_bars,
    @transport.StepLayout(
      loop_length=16,
      step_rate=@transport.StepRate(steps=8),
    ),
  )
  assert_eq(two_bars.loop_length, 16)
  assert_eq(@transport.StepLayout::per_cycle(steps_per_cycle=8).loop_length, 8)
}
