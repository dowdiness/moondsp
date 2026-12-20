///|
#derive(Debug)
priv struct OddStepCount(Int32)

///|
impl @cqc.Arbitrary for OddStepCount with fn arbitrary(size, rs) {
  OddStepCount(@cqc.elements([5, 7, 9, 11, 13]).run(size, rs))
}

///|
impl @cqc.Shrink for OddStepCount with fn shrink(self) {
  @cqc.Shrink::shrink((self.0 - 5) / 2)
  .filter(k => k >= 0)
  .map(k => OddStepCount(5 + k * 2))
}

///|
#derive(Debug)
priv struct RoundedSkipBpm(Double)

///|
impl @cqc.Arbitrary for RoundedSkipBpm with fn arbitrary(size, rs) {
  RoundedSkipBpm(
    @cqc.int_range(120, 240, inclusive=true)
    .map(b => b.to_double())
    .run(size, rs),
  )
}

///|
impl @cqc.Shrink for RoundedSkipBpm with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 120.0)
  .filter(d => d >= 0.0)
  .map(d => RoundedSkipBpm(120.0 + d))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct RoundedSkipCase {
  step_count : OddStepCount
  bpm : RoundedSkipBpm
}

///|
#derive(Debug)
priv struct SlowBpmCase(Int32)

///|
impl @feat.Enumerable for SlowBpmCase with fn enumerate() {
  @feat.finite(
    @list.List([
      SlowBpmCase(60),
      SlowBpmCase(80),
      SlowBpmCase(100),
      SlowBpmCase(120),
      SlowBpmCase(150),
      SlowBpmCase(200),
    ]),
  )
}

///|
#derive(Debug)
priv struct BaseSlowBpm(Int32)

///|
impl @cqc.Arbitrary for BaseSlowBpm with fn arbitrary(size, rs) {
  BaseSlowBpm(@cqc.elements([60, 80, 100, 120, 150, 200]).run(size, rs))
}

///|
impl @cqc.Shrink for BaseSlowBpm with fn shrink(self) {
  if self.0 > 60 {
    [BaseSlowBpm(60)].iter()
  } else {
    Iter::empty()
  }
}

///|
#derive(Debug)
priv struct TempoChain(Array[Double])

///|
impl @cqc.Arbitrary for TempoChain with fn arbitrary(size, rs) {
  TempoChain(
    @cqc.int_range(1, 4, inclusive=true)
    .flat_map(n => {
      @cqc.int_range(60, 300, inclusive=true)
      .map(b => b.to_double())
      .array_with_size(n)
    })
    .run(size, rs),
  )
}

///|
impl @cqc.Shrink for TempoChain with fn shrink(self) {
  @cqc.Shrink::shrink(self.0)
  .filter(xs => xs.length() >= 1 && xs.iter().all(b => b >= 60.0))
  .map(xs => TempoChain(xs))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct ZeroAdvanceChain {
  bpm1 : BaseSlowBpm
  tempos : TempoChain
}

///|
test "skipping to a rounded boundary plays the same hit as rendering up to it" {
  @cqc.check(
    (c : RoundedSkipCase) => {
      let step_count = c.step_count.0
      let bpm = c.bpm.0
      let hits = [ for i in 0..<step_count => Some(i) ]
      let notes = @transport.Steps::over(hits[:], cycles=2)
      let samples_per_two_cycles = (48000.0 * 480.0 / bpm).to_int()
      let boundary = (samples_per_two_cycles + step_count - 1) / step_count
      let clock_render = at_start(@transport.Tempo(bpm), 48000.0)
      let track_render = @transport.Track(notes, clock_render)
      clock_render.start()
      assert_eq(
        clock_render.begin_block(@transport.BlockFrames(boundary)),
        Completed,
      )
      assert_eq(track_render.begin_block(), Ready)
      while track_render.next_onset() is Step(..) {

      }
      assert_eq(clock_render.begin_block(@transport.BlockFrames(1)), Completed)
      assert_eq(track_render.begin_block(), Ready)
      let render_index = track_render.playhead.index()
      let render_onset = track_render.next_onset()

      let clock_skip = at_start(@transport.Tempo(bpm), 48000.0)
      let track_skip = @transport.Track(notes, clock_skip)
      clock_skip.start()
      assert_eq(clock_skip.advance(boundary.reinterpret_as_uint()), Completed)
      assert_eq(clock_skip.sample(), clock_render.sample() - 1L)
      assert_eq(clock_skip.begin_block(@transport.BlockFrames(1)), Completed)
      assert_eq(track_skip.begin_block(), Ready)
      assert_eq(track_skip.playhead.index(), render_index)
      assert_eq(track_skip.next_onset(), render_onset)
      true
    },
    observe=c => {
      [
        @cqc.classify(
          (48000.0 * 480.0 / c.bpm.0).to_int() % c.step_count.0 != 0,
          "rounded non-integer boundary",
        ),
      ]
    },
    count=40,
  )
}

///|
test "a skip at the slower tempo consumes a hit on the last skipped sample" {
  @feat.small_check_error(
    (bpm_case : SlowBpmCase) => {
      let slow_bpm = bpm_case.0
      let fast_bpm = slow_bpm * 2
      let step_samples_slow = 48000 * 240 / (slow_bpm * 16)
      let clock = at_start(@transport.Tempo(fast_bpm.to_double()), 48000.0)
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
      clock.set_tempo(@transport.Tempo(slow_bpm.to_double()))
      assert_eq(
        clock.advance((step_samples_slow - 1).reinterpret_as_uint()),
        Completed,
      )
      assert_eq(clock.begin_block(frame), Completed)
      assert_eq(track.begin_block(), Ready)
      assert_true(track.next_onset() is End)
    },
    max_size=6,
  )
}

///|
test "advancing zero samples after a tempo change preserves the last sample width" {
  @cqc.check(
    (c : ZeroAdvanceChain) => {
      let bpm1 = c.bpm1.0
      let step_samples = 48000 * 240 / (bpm1 * 16)
      let clock = at_start(@transport.Tempo(bpm1.to_double()), 48000.0)
      let notes = @transport.Steps(
        [Some(0), Some(1)],
        @transport.StepRate(steps=16),
      )
      let track = @transport.Track(notes, clock)
      clock.start()
      assert_eq(
        clock.begin_block(@transport.BlockFrames(step_samples + 1)),
        Completed,
      )
      assert_eq(track.begin_block(), Ready)
      assert_true(track.next_onset() is Step(index=0, ..))
      assert_true(
        track.next_onset() is Step(index=1, offset=off, ..) &&
        off == step_samples,
      )
      assert_true(track.next_onset() is End)
      for bpm_next in c.tempos.0 {
        clock.set_tempo(@transport.Tempo(bpm_next))
        assert_eq(clock.advance(0U), Completed)
      }
      assert_eq(clock.begin_block(@transport.BlockFrames(1)), Completed)
      assert_eq(track.begin_block(), Ready)
      assert_true(track.next_onset() is End)
      true
    },
    observe=c => {
      [
        @cqc.classify(
          c.tempos.0.length() > 1,
          "chained tempo changes + 0 advance",
        ),
      ]
    },
    count=40,
  )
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
