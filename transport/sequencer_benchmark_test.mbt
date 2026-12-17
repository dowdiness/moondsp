///|
/// One second at 48 kHz in 128-frame blocks, at 120 BPM.
const BENCH_BLOCKS : Int32 = 375

///|
fn bench_steps(dense : Bool) -> Array[Int32?] {
  [
    for i in 0..<16 => if dense || i % 4 == 0 { Some(i + 1) } else { None }
  ]
}

///|
fn sequencer_second(steps : Array[Int32?]) -> Int64 raise {
  let sequencer = @transport.Sequencer(
    @transport.Steps::over(steps[:], cycles=1),
    @transport.Tempo(120.0),
    sample_rate=@transport.SampleRate(48000.0),
  )
  sequencer.start()
  let frames = @transport.BlockFrames(128)
  let mut sum = 0L
  for _ in 0..<BENCH_BLOCKS {
    guard sequencer.begin_block(frames) is Ready else { fail("block") }
    while sequencer.track.next_onset() is Step(offset~, payload=Some(value), ..) {
      sum += offset.to_int64() * value.to_int64()
    }
  }
  sum
}

///|
/// Edit a single step or switch between two loops before each block.
fn edited_second(steps : Array[Int32?], whole : Bool) -> Int64 raise {
  let edited = @transport.Steps::over(steps[:], cycles=1)
  let sequencer = @transport.Sequencer(
    edited,
    @transport.Tempo(120.0),
    sample_rate=@transport.SampleRate(48000.0),
  )
  sequencer.start()
  let frames = @transport.BlockFrames(128)
  let other = bench_steps(true)
  let cues = [
    sequencer.track.cue(@transport.Steps::over(other[:], cycles=1)),
    sequencer.track.main,
  ]
  let mut sum = 0L
  for block in 0..<BENCH_BLOCKS {
    if whole {
      cues[block % 2].play()
    } else {
      edited[block % 16] = other[block % 16]
    }
    guard sequencer.begin_block(frames) is Ready else { fail("block") }
    while sequencer.track.next_onset() is Step(offset~, payload=Some(value), ..) {
      sum += offset.to_int64() * value.to_int64()
    }
  }
  sum
}

///|
test "bench/transport-sequencer" (b : @bench.T) {
  for dense in [false, true] {
    let steps = bench_steps(dense)
    let label = if dense { "16 hits" } else { "4 hits" }
    b.bench(name="sequencer/\{label}", () => {
      b.keep(sequencer_second(steps) catch { _ => abort("sequencer") })
    })
  }
  let steps = bench_steps(false)
  b.bench(name="sequencer/4 hits, a step edited per block", () => {
    b.keep(edited_second(steps, false) catch { _ => abort("edit") })
  })
  b.bench(name="sequencer/4 hits, other steps played per block", () => {
    b.keep(edited_second(steps, true) catch { _ => abort("play") })
  })
}

///|
/// Time setup separately. At 48 kHz the following playback cases each run
/// for one second. Rewind the same clock so each trial starts at step zero.
test "bench/transport-polymeter" (b : @bench.T) {
  let sample_rate = @transport.SampleRate(48000.0)
  let tempo = @transport.Tempo(120.0)
  let frames = @transport.BlockFrames(128)
  let sixteenths = @transport.StepRate(steps=16)
  let dotted_eighths = @transport.StepRate(steps=16, cycles=3)
  let hi_hat = [Some(1), None, Some(1), None, Some(2), None, None]
  let pattern = hi_hat[:]
  for max_steps in [16, 64, 65536] {
    b.bench(name="setup/\{max_steps} steps", () => {
      b.keep(try! @transport.Steps(pattern, sixteenths, max_steps~))
    })
  }
  for
    (label, length, rate, edit) in [
      ("one bar", 16, sixteenths, false),
      ("seven sixteenths", 7, sixteenths, false),
      ("seven dotted eighths", 7, dotted_eighths, false),
      ("change length and rate", 7, sixteenths, true),
    ] {
    let steps = @transport.Steps(pattern, rate, max_steps=16)
    guard steps.set_loop_length(length) is Accepted else { panic() }
    let clock = @transport.Clock::at_start(tempo, sample_rate)
    let track = @transport.Track(steps, clock)
    b.bench(name="playback/\{label}", () => {
      clock.start()
      let mut sum = 0
      for block in 0..<BENCH_BLOCKS {
        if edit {
          let fill = block % 2 == 1
          guard steps.set_loop_length(if fill { 16 } else { 7 }) is Accepted else {
            panic()
          }
          steps.set_step_rate(if fill { dotted_eighths } else { sixteenths })
        }
        guard clock.begin_block(frames) is Completed else { panic() }
        guard track.begin_block() is Ready else { panic() }
        while track.borrow_next_step() is Some(step) {
          sum += step.index + step.offset + step.payload.unwrap_or(0)
        }
      }
      b.keep(sum)
    })
  }
}

///|
test "bench/transport-edit-size" (b : @bench.T) {
  let clock = @transport.Clock::at_start(
    @transport.Tempo(120.0),
    @transport.SampleRate(48000.0),
  )
  let rate = @transport.StepRate(steps=16)
  let frames = @transport.BlockFrames(128)
  for count in [16, 64, 65536] {
    let notes = @transport.Steps::generate(
      @transport.StepLayout(loop_length=count, step_rate=rate),
      i => Some(i),
    )
    let track = @transport.Track(notes, clock)
    let hits = [Some(2), None]
    b.bench(name="one edit/\{count} steps", () => {
      clock.start()
      let mut sum = 0
      for i in 0..<BENCH_BLOCKS {
        notes[i % count] = hits[i % 2]
        guard clock.begin_block(frames) is Completed else { panic() }
        guard track.begin_block() is Ready else { panic() }
        while track.borrow_next_step() is Some(step) {
          sum += step.payload.unwrap_or(0)
        }
      }
      b.keep(sum)
    })
  }
}
