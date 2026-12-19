///|
fn render_timed_events(
  steps : @transport.Steps[Int32],
  tempo : @transport.Tempo,
  sample_rate : Double,
  timing : @transport.Timing,
  total_frames : Int32,
  block_size : Int32,
) -> Array[(Int32, Int64)] raise {
  let rate = @transport.SampleRate(sample_rate)
  let seq = @transport.Sequencer(steps, tempo, sample_rate=rate, timing~)
  seq.start()
  let out : Array[(Int32, Int64)] = []
  let mut cursor = 0L
  while cursor < total_frames.to_int64() {
    let rem = total_frames - cursor.to_int()
    let n = if rem < block_size { rem } else { block_size }
    assert_eq(seq.begin_block(@transport.BlockFrames(n)), Ready)
    while seq.track.borrow_next_step() is Some(step) {
      out.push((step.index, cursor + step.offset.to_int64()))
    }
    cursor += n.to_int64()
  }
  out
}

///|
test "Timing validation, Neg, Default, Eq, Hash, and Show" {
  let straight = @transport.Timing::straight()
  assert_true(straight.is_straight())
  assert_eq(straight, Default::default())
  assert_eq(straight.swing(), 0.0)
  assert_eq(straight.delay(), 0.0)
  assert_eq("\{straight}", "straight")

  let feel = @transport.Timing(swing=1.0 / 3.0, delay=0.04)
  assert_false(feel.is_straight())
  assert_eq(feel.swing(), 1.0 / 3.0)
  assert_eq(feel.delay(), 0.04)
  assert_eq("\{feel}", "swing(+33.3%), delay(+4.0%)")

  let inv = -feel
  assert_eq(inv.swing(), -1.0 / 3.0)
  assert_eq(inv.delay(), -0.04)
  assert_eq(-inv, feel)
  assert_eq("\{inv}", "swing(-33.3%), delay(-4.0%)")

  let only_delay = @transport.Timing(delay=-0.05)
  assert_eq("\{only_delay}", "delay(-5.0%)")

  // Quantization equivalence: values rounding to the same 1/6000 unit are Eq & Hash equal
  let q1 = @transport.Timing(swing=1.0 / 3.0 + 0.00001)
  let q2 = @transport.Timing(swing=1.0 / 3.0 - 0.00001)
  assert_eq(q1, q2)
  assert_eq(Hash::hash(q1), Hash::hash(q2))

  // Boundary values ±0.5 succeed
  let max_pos = @transport.Timing(swing=0.5, delay=0.5)
  let max_neg = -max_pos
  assert_eq(max_pos.swing(), 0.5)
  assert_eq(max_neg.delay(), -0.5)

  // Out-of-range and non-finite values fail closed
  let bad_swing_hi = Ok(@transport.Timing(swing=0.51)) catch { e => Err(e) }
  assert_true(bad_swing_hi is Err(SwingOutOfRange(_)))
  let bad_swing_lo = Ok(@transport.Timing(swing=-0.51)) catch { e => Err(e) }
  assert_true(bad_swing_lo is Err(SwingOutOfRange(_)))
  let bad_delay = Ok(@transport.Timing(delay=0.6)) catch { e => Err(e) }
  assert_true(bad_delay is Err(DelayOutOfRange(_)))
  let nan = 0.0 / 0.0
  let inf = 1.0 / 0.0
  assert_true(
    (Ok(@transport.Timing(swing=nan)) catch { e => Err(e) })
    is Err(SwingOutOfRange(_)),
  )
  assert_true(
    (Ok(@transport.Timing(delay=inf)) catch { e => Err(e) })
    is Err(DelayOutOfRange(_)),
  )
}

///|
test "Timing swing and positive/negative delay exact sample positions" {
  // 120 BPM, 48 kHz -> 1 cycle (4 beats) = 96,000 samples; 16th note = 6,000 samples.
  let steps = @transport.Steps(
    [Some(0), Some(1), Some(2), Some(3)],
    @transport.StepRate(steps=16),
  )
  let tempo = @transport.Tempo(120.0)

  // Triplet swing +1/3 -> odd steps delayed by exactly 2,000 samples (0, 8000, 12000, 20000)
  let triplet = render_timed_events(
    steps,
    tempo,
    48000.0,
    @transport.Timing(swing=1.0 / 3.0),
    24000,
    128,
  )
  assert_eq(triplet, [(0, 0L), (1, 8000L), (2, 12000L), (3, 20000L)])

  // Positive delay +0.1 -> all steps shifted +600 samples
  let delayed = render_timed_events(
    steps,
    tempo,
    48000.0,
    @transport.Timing(delay=0.1),
    24000,
    128,
  )
  assert_eq(delayed, [(0, 600L), (1, 6600L), (2, 12600L), (3, 18600L)])

  // Negative delay -0.1 -> step 0 clamps to frame 0; steps 1..4 fire 600 samples early
  let pushed = render_timed_events(
    steps,
    tempo,
    48000.0,
    @transport.Timing(delay=-0.1),
    24000,
    128,
  )
  assert_eq(pushed, [(0, 0L), (1, 5400L), (2, 11400L), (3, 17400L), (0, 23400L)])

  // Extreme corner: swing=-0.5 and delay=-0.5 -> steps 0 and 1 both land at frame 0,
  // step 2 at 9000, step 3 at 12000
  let extreme = render_timed_events(
    steps,
    tempo,
    48000.0,
    @transport.Timing(swing=-0.5, delay=-0.5),
    18000,
    128,
  )
  assert_eq(extreme, [(0, 0L), (1, 0L), (2, 9000L), (3, 12000L)])
}

///|
test "polymetric 7-step loop swings against global step parity" {
  // 120 BPM, 48 kHz, 16th notes = 6000 samples/step.
  // 7-step loop with swing=+0.25 (+1500 samples on odd global steps):
  // global step 0 (idx 0): 0
  // global step 6 (idx 6): 36000 (even)
  // global step 7 (idx 0 of 2nd loop): 42000 + 1500 = 43500 (odd!)
  let slots : Array[Int32?] = [ for i in 0..<7 => Some(i) ]
  let steps = @transport.Steps(slots[:], @transport.StepRate(steps=16))
  let events = render_timed_events(
    steps,
    @transport.Tempo(120.0),
    48000.0,
    @transport.Timing(swing=0.25),
    48000,
    128,
  )
  assert_eq(events, [
    (0, 0L),
    (1, 7500L),
    (2, 12000L),
    (3, 19500L),
    (4, 24000L),
    (5, 31500L),
    (6, 36000L),
    (0, 43500L),
  ])
}

///|
test "Playhead index and phase track Timing boundaries" {
  let steps = @transport.Steps(
    [Some(0), Some(1), Some(2), Some(3)],
    @transport.StepRate(steps=16),
  )
  let seq = @transport.Sequencer(
    steps,
    @transport.Tempo(120.0),
    sample_rate=@transport.SampleRate(48000.0),
    timing=@transport.Timing(swing=0.25, delay=0.1),
  )
  seq.start()
  // Step 0 fires at 600, step 1 fires at 8100 (width = 7500).
  // Before step 0 fires (at 300 samples): index=0, phase=0/1.
  assert_eq(seq.begin_block(@transport.BlockFrames(300)), Ready)
  assert_eq(seq.track.playhead.index(), 0)
  assert_eq(seq.track.playhead.phase(), @time.Rational(0L, 1L))
  while seq.track.borrow_next_step() is Some(_) {

  }
  // Advance to sample 4350 (= 600 + 3750, exact midpoint of step 0 [600, 8100))
  assert_eq(seq.begin_block(@transport.BlockFrames(4050)), Ready)
  assert_eq(seq.track.playhead.index(), 0)
  assert_eq(seq.track.playhead.phase(), @time.Rational(1L, 2L))
  while seq.track.borrow_next_step() is Some(_) {

  }
  // Advance to sample 8100 (exact start of step 1 [8100, 12600))
  assert_eq(seq.begin_block(@transport.BlockFrames(3750)), Ready)
  assert_eq(seq.track.playhead.index(), 1)
  assert_eq(seq.track.playhead.phase(), @time.Rational(0L, 1L))
  while seq.track.borrow_next_step() is Some(_) {

  }
}

///|
test "Cue::play preserves track Timing and fast-forward matches rendering" {
  let a = @transport.Steps([Some(10), Some(20)], @transport.StepRate(steps=16))
  let b = @transport.Steps([Some(30), Some(40)], @transport.StepRate(steps=16))
  let timing = @transport.Timing(swing=0.25, delay=0.05)

  for skip in [false, true] {
    let clock = @transport.Clock::at_start(
      @transport.Tempo(120.0),
      @transport.SampleRate(48000.0),
    )
    let track = @transport.Track(a, clock, timing~)
    let cue_b = track.cue(b)
    clock.start()
    cue_b.play()
    assert_eq(track.timing(), timing)
    // Step 1 fires at 6000 + 1500 + 300 = 7800
    if skip {
      assert_eq(clock.advance(7800U), Completed)
    } else {
      assert_eq(clock.begin_block(@transport.BlockFrames(7800)), Completed)
      assert_eq(track.begin_block(), Ready)
      while track.borrow_next_step() is Some(_) {

      }
    }
    assert_eq(clock.begin_block(@transport.BlockFrames(1)), Completed)
    assert_eq(track.begin_block(), Ready)
    assert_eq(track.playhead.index(), 1)
    assert_true(track.next_onset() is Step(index=1, offset=0, payload=Some(40)))
    assert_true(track.next_onset() is End)
  }
}

///|
test "prop: Timing rendering is block-size invariant and monotonic" {
  @qc.quick_check_fn_error(
    (input : (Byte, Byte, Byte, Byte)) => {
      let (raw_swing, raw_delay, raw_len, raw_block) = input
      let swing = (raw_swing.to_int() % 101 - 50).to_double() / 100.0
      let delay = (raw_delay.to_int() % 101 - 50).to_double() / 100.0
      let loop_len = 1 + raw_len.to_int() % 11
      let block_size = 1 + raw_block.to_int() % 256
      let slots : Array[Int32?] = [ for i in 0..<loop_len => Some(i) ]
      let steps = @transport.Steps(slots[:], @transport.StepRate(steps=16))
      let timing = @transport.Timing(swing~, delay~)
      let tempo = @transport.Tempo(123.45)
      let single = render_timed_events(steps, tempo, 48000.0, timing, 16000, 1)
      let chunked = render_timed_events(
        steps, tempo, 48000.0, timing, 16000, block_size,
      )
      guard single == chunked else { return false }
      for i in 1..<single.length() {
        if single[i].1 < single[i - 1].1 {
          return false
        }
      }
      true
    },
    max_success=60,
  )
}

///|
test "set_timing updates micro-timing cleanly between blocks" {
  let steps = @transport.Steps(
    [Some(0), Some(1), Some(2), Some(3)],
    @transport.StepRate(steps=16),
  )
  let seq = @transport.Sequencer(
    steps,
    @transport.Tempo(120.0),
    sample_rate=@transport.SampleRate(48000.0),
  )
  seq.start()
  let swung = @transport.Timing(swing=0.25)
  assert_eq(seq.track.timing(), @transport.Timing::straight())

  // Block 0: [0, 6000) straight -> step 0 fires at 0
  assert_eq(seq.begin_block(@transport.BlockFrames(6000)), Ready)
  assert_true(
    seq.track.next_onset() is Step(index=0, offset=0, payload=Some(0)),
  )
  assert_true(seq.track.next_onset() is End)

  // Switch to swing=+0.25 before block 1 -> step 1 now fires at 7500 (offset 1500)
  seq.track.set_timing(swung)
  assert_eq(seq.track.timing(), swung)
  assert_eq(seq.track.timing(), swung)
  assert_eq(seq.begin_block(@transport.BlockFrames(6000)), Ready)
  assert_true(
    seq.track.next_onset() is Step(index=1, offset=1500, payload=Some(1)),
  )
  assert_true(seq.track.next_onset() is End)

  // Invert feel (-swung -> swing=-0.25) before block 2 [12000, 18000):
  // step 2 fires at 12000 (offset 0), step 3 fires early at 16500 (offset 4500)
  seq.track.set_timing(-swung)
  assert_eq(seq.begin_block(@transport.BlockFrames(6000)), Ready)
  assert_true(
    seq.track.next_onset() is Step(index=2, offset=0, payload=Some(2)),
  )
  assert_true(
    seq.track.next_onset() is Step(index=3, offset=4500, payload=Some(3)),
  )
  assert_true(seq.track.next_onset() is End)
}

///|
test "Playhead phase stays continuous across period boundary when step 0 spans into period 1" {
  // 120 BPM, 48 kHz, 1 step/cycle -> 1 step = 96,000 samples.
  // swing=+0.5, delay=-0.25 -> step 0 clamps to frame 0; step 1 fires at
  // 96,000 + (-24,000 + 48,000) = 120,000 samples (step 0 width = 120,000).
  let steps = @transport.Steps([Some(0), Some(1)], @transport.StepRate(steps=1))
  let clock = @transport.Clock::at_start(
    @transport.Tempo(120.0),
    @transport.SampleRate(48000.0),
  )
  let track = @transport.Track(
    steps,
    clock,
    timing=@transport.Timing(swing=0.5, delay=-0.25),
  )
  clock.start()

  assert_eq(clock.advance(48000U), Completed)
  assert_eq(track.playhead.index(), 0)
  assert_eq(track.playhead.phase(), @time.Rational(2L, 5L))

  assert_eq(clock.advance(47999U), Completed)
  assert_eq(track.playhead.index(), 0)
  assert_eq(track.playhead.phase(), @time.Rational(95999L, 120000L))

  // Frame 96,000 crosses into period_index=1 while still inside global step 0:
  // phase must continue smoothly to 96,000 / 120,000 = 4/5 (80%), not jump.
  assert_eq(clock.advance(1U), Completed)
  assert_eq(track.playhead.index(), 0)
  assert_eq(track.playhead.phase(), @time.Rational(4L, 5L))
}
