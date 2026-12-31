///|
fn render_timed_events(
  steps : @transport.Steps[Int32],
  tempo : @meter.Tempo,
  sample_rate : Double,
  timing : @transport.Timing,
  total_frames : Int32,
  block_size : Int32,
) -> Array[(Int32, Int64)] raise {
  let rate = @meter.SampleRate(sample_rate)
  let seq = Solo(steps, tempo, sample_rate=rate, timing~)
  seq.clock.start()
  let out : Array[(Int32, Int64)] = []
  let mut cursor = 0L
  while cursor < total_frames.to_int64() {
    let rem = total_frames - cursor.to_int()
    let n = if rem < block_size { rem } else { block_size }
    guard seq.clock.next_block(@meter.BlockFrames(n)) is Some(block) else {
      fail("expected block")
    }
    while seq.track.next(block) is Some(step) {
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
  let tempo = @meter.Tempo(120.0)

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
    @meter.Tempo(120.0),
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
  let seq = Solo(
    steps,
    @meter.Tempo(120.0),
    sample_rate=@meter.SampleRate(48000.0),
    timing=@transport.Timing(swing=0.25, delay=0.1),
  )
  seq.clock.start()
  // Step 0 fires at 600, step 1 fires at 8100 (width = 7500).
  // Before step 0 fires (at 300 samples): index=0, phase=0/1.
  guard seq.clock.next_block(@meter.BlockFrames(300)) is Some(b0) else {
    fail("expected b0")
  }
  while seq.track.next(b0) is Some(_) {

  }
  assert_eq(seq.track.playhead.index(), 0)
  assert_eq(seq.track.playhead.phase(), @time.Rational(0L, 1L))
  // Advance to sample 4350 (= 600 + 3750, exact midpoint of step 0 [600, 8100))
  guard seq.clock.next_block(@meter.BlockFrames(4050)) is Some(b1) else {
    fail("expected b1")
  }
  while seq.track.next(b1) is Some(_) {

  }
  assert_eq(seq.track.playhead.index(), 0)
  assert_eq(seq.track.playhead.phase(), @time.Rational(1L, 2L))
  // Advance to sample 8100 (exact start of step 1 [8100, 12600))
  guard seq.clock.next_block(@meter.BlockFrames(3750)) is Some(b2) else {
    fail("expected b2")
  }
  while seq.track.next(b2) is Some(_) {

  }
  assert_eq(seq.track.playhead.index(), 1)
  assert_eq(seq.track.playhead.phase(), @time.Rational(0L, 1L))
}

///|
test "Cue::play preserves track Timing and fast-forward matches rendering" {
  let a = @transport.Steps([Some(10), Some(20)], @transport.StepRate(steps=16))
  let b = @transport.Steps([Some(30), Some(40)], @transport.StepRate(steps=16))
  let timing = @transport.Timing(swing=0.25, delay=0.05)

  for skip in [false, true] {
    let clock = @transport.Clock::at_start(
      @meter.Tempo(120.0),
      @meter.SampleRate(48000.0),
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
      guard clock.next_block(@meter.BlockFrames(7800)) is Some(b0) else {
        fail("expected b0")
      }
      while track.next(b0) is Some(_) {

      }
    }
    guard clock.next_block(@meter.BlockFrames(1)) is Some(b1) else {
      fail("expected b1")
    }
    assert_true(
      track.next_hit(b1) is Some({ index: 1, offset: 0, payload: Some(40), }),
    )
    assert_eq(track.playhead.index(), 1)
    assert_true(track.next_hit(b1) is None)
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
      let tempo = @meter.Tempo(123.45)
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
  let seq = Solo(
    steps,
    @meter.Tempo(120.0),
    sample_rate=@meter.SampleRate(48000.0),
  )
  seq.clock.start()
  let swung = @transport.Timing(swing=0.25)
  assert_eq(seq.track.timing(), @transport.Timing::straight())

  // Block 0: [0, 6000) straight -> step 0 fires at 0
  guard seq.clock.next_block(@meter.BlockFrames(6000)) is Some(b0) else {
    fail("expected b0")
  }
  assert_true(
    seq.track.next_hit(b0) is Some({ index: 0, offset: 0, payload: Some(0), }),
  )
  assert_true(seq.track.next_hit(b0) is None)

  // Switch to swing=+0.25 before block 1 -> step 1 now fires at 7500 (offset 1500)
  seq.track.set_timing(swung)
  assert_eq(seq.track.timing(), swung)
  assert_eq(seq.track.timing(), swung)
  guard seq.clock.next_block(@meter.BlockFrames(6000)) is Some(b1) else {
    fail("expected b1")
  }
  assert_true(
    seq.track.next_hit(b1)
    is Some({ index: 1, offset: 1500, payload: Some(1), }),
  )
  assert_true(seq.track.next_hit(b1) is None)

  // Invert feel (-swung -> swing=-0.25) before block 2 [12000, 18000):
  // step 2 fires at 12000 (offset 0), step 3 fires early at 16500 (offset 4500)
  seq.track.set_timing(-swung)
  guard seq.clock.next_block(@meter.BlockFrames(6000)) is Some(b2) else {
    fail("expected b2")
  }
  assert_true(
    seq.track.next_hit(b2) is Some({ index: 2, offset: 0, payload: Some(2), }),
  )
  assert_true(
    seq.track.next_hit(b2)
    is Some({ index: 3, offset: 4500, payload: Some(3), }),
  )
  assert_true(seq.track.next_hit(b2) is None)
}

///|
test "Playhead phase stays continuous across period boundary when step 0 spans into period 1" {
  // 120 BPM, 48 kHz, 1 step/cycle -> 1 step = 96,000 samples.
  // swing=+0.5, delay=-0.25 -> step 0 clamps to frame 0; step 1 fires at
  // 96,000 + (-24,000 + 48,000) = 120,000 samples (step 0 width = 120,000).
  let steps = @transport.Steps([Some(0), Some(1)], @transport.StepRate(steps=1))
  let clock = @transport.Clock::at_start(
    @meter.Tempo(120.0),
    @meter.SampleRate(48000.0),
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

///|
test "live set_timing mid-step prevents double-triggers, drops, and playhead regression (#689)" {
  let steps = @transport.Steps(
    [Some(0), Some(1), Some(2), Some(3)],
    @transport.StepRate(steps=16),
  )
  let tempo = @meter.Tempo(120.0)
  let rate = @meter.SampleRate(48000.0)
  @cqc.check(
    (c : MidStepSwingCase) => {
      let swing_pct = c.swing_pct
      let swing = swing_pct.to_double() / 100.0
      let shift = 60 * swing_pct
      let cut_block = c.cut_block
      let cut_frame = 6000L + (cut_block * 100).to_int64()
      let swung_step1 = 6000L + shift.to_int64()

      // Case 1: swing 0 -> +swing after step 1 fired at 6000
      let seq_up = Solo(steps, tempo, sample_rate=rate)
      seq_up.clock.start()
      let up_events : Array[(Int32, Int64)] = []
      let mut cursor = 0L
      while cursor < 24000L {
        if cursor == cut_frame {
          seq_up.track.set_timing(@transport.Timing(swing~))
        }
        guard seq_up.clock.next_block(@meter.BlockFrames(100)) is Some(block) else {
          fail("expected block")
        }
        while seq_up.track.next(block) is Some(step) {
          up_events.push((step.index, cursor + step.offset.to_int64()))
        }
        if cursor >= cut_frame && cursor < swung_step1 {
          assert_eq(seq_up.track.playhead.index(), 1)
          if cursor + 100L < swung_step1 {
            assert_eq(seq_up.track.playhead.phase(), @time.Rational(0L, 1L))
          }
        }
        cursor += 100L
      }
      assert_eq(up_events, [
        (0, 0L),
        (1, 6000L),
        (2, 12000L),
        (3, 18000L + shift.to_int64()),
      ])

      // Case 2: +swing -> 0 before step 1 would fire at 6000 + shift
      let seq_down = Solo(
        steps,
        tempo,
        sample_rate=rate,
        timing=@transport.Timing(swing~),
      )
      seq_down.clock.start()
      let down_events : Array[(Int32, Int64)] = []
      let mut cursor2 = 0L
      while cursor2 < 24000L {
        if cursor2 == cut_frame {
          seq_down.track.set_timing(@transport.Timing::straight())
        }
        guard seq_down.clock.next_block(@meter.BlockFrames(100)) is Some(block) else {
          fail("expected block")
        }
        while seq_down.track.next(block) is Some(step) {
          down_events.push((step.index, cursor2 + step.offset.to_int64()))
        }
        cursor2 += 100L
      }
      assert_eq(down_events, [(0, 0L), (1, cut_frame), (2, 12000L), (3, 18000L)])
      true
    },
    count=40,
  )
}

///|
test "live delay changes, set_loop_length, Cue::play, and set_tempo preserve monotonic cursor" {
  @cqc.check(
    (c : LiveDelayLoopCase) => {
      let delay_pct = c.delay_pct.0
      let delay = delay_pct.to_double() / 100.0
      let new_loop = c.new_loop.0
      let steps = @transport.Steps(
        [Some(0), Some(1), Some(2), Some(3), Some(4), Some(5), Some(6), Some(7)],
        @transport.StepRate(steps=16),
      )
      let alt_same_rate = @transport.Steps(
        [Some(10), Some(11), Some(12), Some(13)],
        @transport.StepRate(steps=16),
      )
      let alt_diff_rate = @transport.Steps(
        [Some(20), Some(21), Some(22)],
        @transport.StepRate(steps=12),
      )
      let clock = @transport.Clock::at_start(
        @meter.Tempo(120.0),
        @meter.SampleRate(48000.0),
      )
      let track = @transport.Track(steps, clock)
      let cue_same = track.cue(alt_same_rate)
      let cue_diff = track.cue(alt_diff_rate)
      clock.start()

      guard clock.next_block(@meter.BlockFrames(300)) is Some(b0) else {
        fail("expected b0")
      }
      assert_true(
        track.next_hit(b0) is Some({ index: 0, offset: 0, payload: Some(0), }),
      )
      assert_true(track.next_hit(b0) is None)

      // Positive delay mid-step must not re-trigger step 0.
      track.set_timing(@transport.Timing(delay~))
      let delay_samples = 60 * delay_pct
      guard clock.next_block(@meter.BlockFrames(delay_samples)) is Some(b1) else {
        fail("expected b1")
      }
      assert_true(track.next_hit(b1) is None)
      assert_eq(track.playhead.index(), 0)

      // Shrink loop length and double tempo (120 -> 240 BPM): step 1 fires without regression.
      assert_true(steps.set_loop_length(new_loop) is Accepted)
      clock.set_tempo(@meter.Tempo(240.0))
      guard clock.next_block(@meter.BlockFrames(3000)) is Some(b2) else {
        fail("expected b2")
      }
      let expected_offset1 = 3000 - 150
      assert_true(
        track.next_hit(b2) is Some({ index: 1, offset: o1, payload: Some(1), }) &&
        o1 == expected_offset1,
      )
      assert_true(track.next_hit(b2) is None)

      // Switch to same-rate cue -> continues monotonically to step 2 (payload 12).
      cue_same.play()
      guard clock.next_block(@meter.BlockFrames(3000)) is Some(b3) else {
        fail("expected b3")
      }
      assert_true(
        track.next_hit(b3) is Some({ index: 2, offset: o2, payload: Some(12), }) &&
        o2 == expected_offset1,
      )
      assert_true(track.next_hit(b3) is None)

      // Switch to different-rate cue and straighten timing -> re-syncs cleanly without panic.
      cue_diff.play()
      track.set_timing(@transport.Timing::straight())
      guard clock.next_block(@meter.BlockFrames(4000)) is Some(b4) else {
        fail("expected b4")
      }
      let mut saw_alt = false
      while track.next_hit(b4) is Some({ payload: Some(p), .. }) {
        if p >= 20 && p <= 22 {
          saw_alt = true
        }
      }
      assert_true(saw_alt)
      true
    },
    count=30,
  )
}

///|
test "prop: arbitrary per-block random set_timing never duplicates, drops, or regresses playhead" {
  @qc.quick_check_fn_error(
    (input : (Byte, Byte, Byte)) => {
      let (seed_byte, raw_len, raw_block) = input
      let loop_len = 5 + raw_len.to_int() % 11
      let block_size = 16 + raw_block.to_int() % 240
      let slots : Array[Int32?] = [ for i in 0..<loop_len => Some(i) ]
      let steps = @transport.Steps(slots[:], @transport.StepRate(steps=16))
      let seq = Solo(
        steps,
        @meter.Tempo(140.0),
        sample_rate=@meter.SampleRate(48000.0),
      )
      seq.clock.start()
      let mut state = seed_byte.to_int() + 17
      let mut expected_step = 0
      let mut last_playhead_global = 0
      let mut last_playhead_idx = 0
      let mut cursor = 0
      while cursor < 48000 {
        // Deterministic pseudo-random Timing every block
        state = (state * 1103515245 + 12345) & 0x7fffffff
        let sw = ((state >> 16) % 101 - 50).to_double() / 100.0
        state = (state * 1103515245 + 12345) & 0x7fffffff
        let dl = ((state >> 16) % 101 - 50).to_double() / 100.0
        seq.track.set_timing(@transport.Timing(swing=sw, delay=dl))
        guard seq.clock.next_block(@meter.BlockFrames(block_size))
          is Some(block) else {
          return false
        }
        while seq.track.next(block) is Some(step) {
          if step.index != expected_step % loop_len {
            return false
          }
          expected_step += 1
        }
        let ph_idx = seq.track.playhead.index()
        // Playhead index must advance forward mod loop_len (never step backward by 1)
        let delta = (ph_idx - last_playhead_idx + loop_len) % loop_len
        if delta > loop_len / 2 {
          return false
        }
        last_playhead_global += delta
        last_playhead_idx = ph_idx
        cursor += block_size
      }
      expected_step > 0 && last_playhead_global >= expected_step - 1
    },
    max_success=60,
  )
}

///|
#derive(Debug)
priv struct MidStepSwingCase {
  swing_pct : Int32
  cut_block : Int32
}

///|
impl @cqc.Arbitrary for MidStepSwingCase with fn arbitrary(size, rs) {
  @cqc.int_range(10, 46, inclusive=false)
  .flat_map(swing_pct => {
    let max_blocks = (60 * swing_pct - 1) / 100
    @cqc.int_range(1, max_blocks + 1, inclusive=false).map(cut_block => MidStepSwingCase::{
      swing_pct,
      cut_block,
    })
  })
  .run(size, rs)
}

///|
impl @cqc.Shrink for MidStepSwingCase with fn shrink(self) {
  @cqc.Shrink::shrink((self.swing_pct, self.cut_block))
  .filter(t => t.0 >= 10 && t.1 >= 1 && t.1 <= (60 * t.0 - 1) / 100)
  .map(t => MidStepSwingCase::{ swing_pct: t.0, cut_block: t.1, })
}

///|
#derive(Debug)
priv struct LiveDelayPct(Int32)

///|
impl @cqc.Arbitrary for LiveDelayPct with fn arbitrary(size, rs) {
  LiveDelayPct(@cqc.int_range(5, 24, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for LiveDelayPct with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 5)
  .filter(d => d >= 0)
  .map(d => LiveDelayPct(5 + d))
}

///|
#derive(Debug)
priv struct LiveLoopLen(Int32)

///|
impl @cqc.Arbitrary for LiveLoopLen with fn arbitrary(size, rs) {
  LiveLoopLen(@cqc.int_range(3, 7, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for LiveLoopLen with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 3)
  .filter(d => d >= 0)
  .map(d => LiveLoopLen(3 + d))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct LiveDelayLoopCase {
  delay_pct : LiveDelayPct
  new_loop : LiveLoopLen
}

///|
/// Read `count` steps of the next block and stop there, without asking for
/// the `None` that ends it.
fn take_steps(
  clock : @transport.Clock,
  track : @transport.Track[Int32],
  frames : Int32,
  count : Int32,
) -> Array[(Int32, Int32)] raise {
  guard clock.next_block(@meter.BlockFrames(frames)) is Some(block) else {
    fail("expected block")
  }
  let steps = []
  for _ in 0..<count {
    guard track.next(block) is Some({ index, offset, .. }) else {
      fail("expected step")
    }
    steps.push((index, offset))
  }
  steps
}

///|
test "a reader that takes every step, but not the None that ends the block, gets no step twice after a later timing" {
  // 48 kHz, 120 BPM, sixteenths: a step every 6,000 samples.
  let clock = @transport.Clock::at_start(
    @meter.Tempo(120.0),
    @meter.SampleRate(48000.0),
  )
  let notes = @transport.Steps(
    [Some(0), Some(1), Some(2), Some(3)],
    @transport.StepRate(steps=16),
  )
  let track = @transport.Track(notes, clock)
  clock.start()
  assert_eq(take_steps(clock, track, 6001, 2), [(0, 0), (1, 6000)])
  // 0.4 of a step is 2,400 samples: step 2 moves from 12,000 to 14,400.
  track.set_timing(@transport.Timing(delay=0.4))
  // Samples 6,001 to 12,000: step 1 has played, step 2 is not due.
  guard clock.next_block(@meter.BlockFrames(6000)) is Some(block) else {
    fail("expected block")
  }
  assert_true(track.next(block) is None)
  // Samples 12,001 to 18,000: 14,400 - 12,001 = 2,399.
  assert_eq(take_steps(clock, track, 6000, 1), [(2, 2399)])
}

///|
test "a reader that takes every step, but not the None that ends the block, loses no step after an earlier timing" {
  let clock = @transport.Clock::at_start(
    @meter.Tempo(120.0),
    @meter.SampleRate(48000.0),
  )
  let notes = @transport.Steps(
    [Some(0), Some(1), Some(2), Some(3)],
    @transport.StepRate(steps=16),
  )
  let track = @transport.Track(notes, clock)
  clock.start()
  assert_eq(take_steps(clock, track, 6000, 1), [(0, 0)])
  // Step 1 moves from 6,000 back to 3,600, behind the next block: it plays
  // at once. Step 2 moves to 9,600, which is 3,600 into that block.
  track.set_timing(@transport.Timing(delay=-0.4))
  assert_eq(take_steps(clock, track, 6000, 2), [(1, 0), (2, 3600)])
}
