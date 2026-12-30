///|
/// One second of a playing score, block by block: what starts, and what it is
/// set to. Nothing of the sound is computed.
test "bench/reading a score while it plays" (b : @bench.T) {
  let steps = "note(\"60 [62 64] 65 67\")"
  for
    each in [
      ("steps", steps),
      (
        "weighted steps, euclid", "stack(note(\"60@3 62 64@2\"), s(\"bd(3,8)\"))",
      ),
      (
        "time operations",
        "\{steps}.fast(3).rev().early(0.125).iter(4).every(3, fast(2)).scramble(4).ply(2)",
      ),
      (
        "eight layers with patterns of controls",
        "stack(\{Array::make(8, steps).join(", ")}).gain(sine.slow(4)).pan(\"-1 0 1\").lpf(saw.range(200, 4000).fast(2)).rev()",
      ),
      ("sides of sides", "\{steps}.gain(sine).jux(rev()).jux(fast(2))"),
    ] {
    let (name, text) = each
    let clock = @transport.Clock::at_start(
      @meter.Tempo(120.0),
      @meter.SampleRate(48000.0),
    )
    let run = @core.performance(clock.grid(), @meter.BlockFrames(128))
    @core.restart(run, finish_score(@mini.PlaybackInput::text(text)))
    let notes = @read.notes(run)
    let reader = @read.control_reader()
    let controls = @read.Controls()
    b.bench(name~, fn() {
      clock.reset()
      let mut sum = 0.0
      for _ in 0..<375 {
        ignore(@read.begin_block(run, clock.tick(), clock.tempo()))
        while @read.next_member(run) {
          for i in 0..<@read.note_count(notes) {
            if @read.is_onset(notes, i) {
              controls.read_onset(reader, notes, i)
              sum += controls[Gain].unwrap_or(1.0)
            }
          }
        }
        ignore(clock.advance(128U))
      }
      b.keep(sum)
    })
  }
}

///|
/// What a sounding note reads of its controls in one second.
test "bench/following controls" (b : @bench.T) {
  let clock = @transport.Clock::at_start(
    @meter.Tempo(120.0),
    @meter.SampleRate(48000.0),
  )
  let run = @core.performance(clock.grid(), @meter.BlockFrames(128))
  @core.restart(
    run,
    finish_score(
      @mini.PlaybackInput::text(
        "note(\"60\").gain(sine.slow(4)).pan(\"-1 0 1\").lpf(saw.range(200, 4000).fast(2)).fast(3).rev().early(0.125)",
      ),
    ),
  )
  ignore(@read.begin_block(run, clock.tick(), clock.tempo()))
  assert_true(@read.next_member(run))
  let follower = @read.follower()
  @read.follow_note(follower, @read.notes(run), 0, [Gain, Pan, LowpassCutoff])
  let reader = @read.control_reader()
  let controls = @read.Controls()
  b.bench(name="three controls", fn() {
    let mut sum = 0.0
    for block in 0..<375 {
      ignore(
        controls.read_follow(
          follower,
          reader,
          block.to_int64() * 128L * 120000L,
        ),
      )
      sum += controls[Gain].unwrap_or(1.0)
    }
    b.keep(sum)
  })
}

///|
/// All that is done to a text before it can be played.
test "bench/compiling a score" (b : @bench.T) {
  let steps = "note(\"60 [62 64] 65 67\").gain(sine.slow(4))"
  let input = @mini.PlaybackInput::text(
    "stack(\{Array::make(8, steps).join(", ")}).fast(3).every(3, fast(2)).ply(2).rev()",
  )
  b.bench(name="eight layers", fn() {
    b.keep(finish_score(input)) catch {
      _ => abort("not a score")
    }
  })
}
