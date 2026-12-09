///|
test "two cycles of drum steps play at the transport tempo under different block partitions" {
  let table = [Some("bd"), None, None, None, Some("sd"), None, None, None]
  let expected = [(0L, "bd"), (96000L, "sd"), (192000L, "bd")]
  for partition in [[256], [127, 1024, 17]] {
    let sequencer = @transport.Sequencer(
      @transport.Steps::over_cycles(table[:], cycles=2),
      @transport.Tempo(120.0),
      sample_rate=@transport.SampleRate(48000.0),
    )
    sequencer.start()
    assert_eq(played(sequencer, partition, 192001L), expected)
  }
}

///|
test "tempo changes preserve the phase of a running two-cycle grid" {
  let table = [ for step in 0..<8 => Some(step) ]
  let sequencer = @transport.Sequencer(
    @transport.Steps::over_cycles(table[:], cycles=2),
    @transport.Tempo(120.0),
    sample_rate=@transport.SampleRate(48000.0),
  )
  sequencer.start()
  // At 108000 the playhead is halfway through step 4. Halving the tempo
  // leaves half of a new 48000-sample step before step 5.
  assert_eq(
    played(sequencer, [127, 4096], 300000L, changes=[
      (108000L, SetTempo(@transport.Tempo(60.0))),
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
  assert_eq(sequencer.current_step(), 0)
  assert_eq(sequencer.step_phase_num(), 1L)
  assert_eq(sequencer.step_phase_den(), 2L)
}

///|
test "a new loop length takes effect next block without restarting the shared clock position" {
  let old = [Some(0), Some(1), Some(2), Some(3)]
  let replacement = [ for step in 0..<8 => Some(10 + step) ]
  let sequencer = @transport.Sequencer(
    @transport.Steps(old[:]),
    @transport.Tempo(120.0),
    sample_rate=@transport.SampleRate(48000.0),
  )
  sequencer.start()
  advance_to(sequencer, [1024], 118000L)
  assert_true(sequencer.begin_block(@transport.BlockFrames(4000)) is None)
  sequencer.play(@transport.Steps::over_cycles(replacement[:], cycles=2))
  assert_eq(sequencer.current_step(), 1)
  assert_eq(sequencer.next_onset(), Some(1))
  assert_eq(sequencer.onset_offset(), 2000)
  assert_eq(sequencer.next_onset(), None)
  assert_true(sequencer.begin_block(@transport.BlockFrames(2000)) is None)
  assert_eq(sequencer.current_step(), 5)
  assert_eq(sequencer.step_phase_num(), 1L)
  assert_eq(sequencer.step_phase_den(), 6L)
  assert_eq(sequencer.next_onset(), None)
  // Playback is now at frame 124000. The next step is at 144000, not at the
  // start of the replacement block or one step after the swap.
  assert_eq(played(sequencer, [127], 20001L), [(20000L, 16)])
}

///|
test "multi-cycle steps require a positive loop with the same number of steps per cycle" {
  let table = [Some(0), None, None, None]
  for cycles in [0, -1, 3, 5] {
    try @transport.Steps::over_cycles(table[:], cycles~) catch {
      @transport.InvalidStepCount => ()
    } noraise {
      _ => fail("accepted a four-step grid over \{cycles} cycles")
    }
  }
}

///|
test "a long loop reaches its exact high step at the maximum sample rate" {
  // At 384 kHz and 1000 BPM one cycle takes 92160 samples. Advance to
  // cycle 12000 and half a cycle: step 48002 in a four-steps-per-cycle grid.
  let table = [ for i in 0..<65536 => if i == 48002 { Some(i) } else { None } ]
  let clock = @transport.Clock::at_start(
    @transport.Tempo(1000.0),
    @transport.SampleRate(384000.0),
  )
  let cursor = @transport.StepCursor(
    @transport.Steps::over_cycles(table[:], cycles=16384),
    clock,
  )
  clock.start()
  assert_true(clock.advance(1105966080U) is None)
  assert_true(clock.begin_block(@transport.BlockFrames(1)) is None)
  assert_true(cursor.begin_block() is None)
  assert_eq(cursor.current_step(), 48002)
  assert_eq(cursor.next_onset(), Some(48002))
  assert_eq(cursor.onset_offset(), 0)
  assert_eq(cursor.next_onset(), None)
}
