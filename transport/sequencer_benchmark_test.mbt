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
  let sequencer = @transport.Sequencer::Sequencer(
    @transport.Steps::over(steps[:], cycles=1),
    @transport.Tempo(120.0),
    sample_rate=@transport.SampleRate(48000.0),
  )
  sequencer.start()
  let frames = @transport.BlockFrames::BlockFrames(128)
  let mut sum = 0L
  for _ in 0..<BENCH_BLOCKS {
    guard sequencer.begin_block(frames) is Ready else { fail("block") }
    while sequencer.next_onset() is { offset, payload: Some(value), } {
      sum += offset.to_int64() * value.to_int64()
    }
  }
  sum
}

///|
/// `sequencer_second` with a step edited before every block, or other steps
/// played from every block, from values made before playing.
fn edited_second(steps : Array[Int32?], whole : Bool) -> Int64 raise {
  let edited = @transport.Steps::over(steps[:], cycles=1)
  let sequencer = @transport.Sequencer::Sequencer(
    edited,
    @transport.Tempo(120.0),
    sample_rate=@transport.SampleRate(48000.0),
  )
  sequencer.start()
  let frames = @transport.BlockFrames::BlockFrames(128)
  let other = bench_steps(true)
  let tables = [@transport.Steps::over(other[:], cycles=1), edited]
  let mut sum = 0L
  for block in 0..<BENCH_BLOCKS {
    if whole {
      sequencer.play(tables[block % 2])
    } else {
      edited[block % 16] = other[block % 16]
    }
    guard sequencer.begin_block(frames) is Ready else { fail("block") }
    while sequencer.next_onset() is { offset, payload: Some(value), } {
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
