///|
const RATE : Int32 = 48000

///|
const BLOCK : Int32 = 128

///|
fn player(
  block_size~ : Int32 = BLOCK,
  gain~ : Double = 0.5,
) -> @player.Player raise {
  let player = @player.Player(
    @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(RATE.to_double()),
      block_size~,
    ),
    @sounds.standard(),
  )
  player.set_gain(gain)
  player
}

///|
fn compile(player : @player.Player, source : String) -> @player.Score raise {
  player.compile(@mini.PlaybackInput::text(source))
}

///|
fn raised(f : () -> Unit raise) -> Error? {
  try {
    f()
    None
  } catch {
    error => Some(error)
  }
}

///|
fn energy(samples : ReadOnlyArray[Double], from : Int32, to : Int32) -> Double {
  let mut total = 0.0
  for i in (from * 2)..<(to * 2) {
    total += samples[i].abs()
  }
  total
}

///|
test "a render is the player's own blocks, left first, cut to the frames asked for" {
  let source = "note(\"60 [64 67]\").pan(\"0 1\").room(0.5)"
  let length = BLOCK * 7 + 104
  let rendering = player(gain=0.3)
  let samples = @render.render(
    rendering,
    compile(rendering, source),
    @render.Frames(length.to_int64()),
  )
  assert_eq(samples.length(), length * 2)
  let direct = player(gain=0.3)
  direct.restart(compile(direct, source))
  let left = @moondsp.AudioBuffer::filled(BLOCK)
  let right = @moondsp.AudioBuffer::filled(BLOCK)
  for block in 0..<8 {
    guard direct.process(left, right) is None else { fail("player refused") }
    for i in 0..<@cmp.minimum(BLOCK, length - block * BLOCK) {
      let frame = block * BLOCK + i
      assert_eq(samples[frame * 2], left.get(i))
      assert_eq(samples[frame * 2 + 1], right.get(i))
    }
  }
  assert_true(energy(samples, 0, length) > 0.0)
}

///|
test "a song's end sample, plus a tail, renders its releases and reverb" {
  let song = "song(bpm(90),section(\"a\",3/4,note(\"60\").release(0.3).room(1)),part(\"a1\",\"a\"))"
  let rendering = player()
  let score = compile(rendering, song)
  guard score.end() is Some(end_) &&
    score.sample_at(end_, sample_rate=@moondsp.SampleRate(RATE.to_double()))
    is Some(end_sample) else {
    fail("expected a song that ends")
  }
  let tail = RATE / 2
  let samples = @render.render(
    rendering,
    score,
    @render.Frames(end_sample + tail.to_int64()),
  )
  assert_true(rendering.state() is Ended)
  assert_eq(rendering.sample_position(), end_sample.to_double())
  let end_frame = end_sample.to_int()
  assert_true(energy(samples, end_frame, end_frame + tail) > 0.0)
}

///|
test "frames are a count that one array of stereo samples holds" {
  for count in [-1L, 1073741824L] {
    assert_true(
      raised(() => ignore(@render.Frames(count)))
      is Some(@render.FramesOutOfRange),
    )
  }
  let rendering = player()
  let score = compile(rendering, "note(\"60\")")
  assert_eq(@render.render(rendering, score, @render.Frames(0L)).length(), 0)
}

///|
test "a score compiled for shorter blocks does not render" {
  let rendering = player()
  let score = compile(player(block_size=64), "note(\"60\")")
  assert_true(
    raised(() => ignore(@render.render(rendering, score, @render.Frames(1L))))
    is Some(@player.PlayerError::CompiledForShorterBlocks),
  )
}
