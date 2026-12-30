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
    @presets.standard(),
  )
  assert_true(player.set_gain(gain))
  player
}

///|
fn compile(player : @player.Player, source : String) -> @player.Cue raise {
  player.compile(@mini.compile(source))
}

///|
test "compiling bad Mini text keeps the current performance" {
  let p = player()
  p.compile(@mini.compile("note(\"C4\")")).start()
  assert_eq(p.process(), None)
  let at = p.sample_position()
  try p.compile(@mini.compile("note(")) catch {
    @mini.SourceProblem::Mistake(_, _) => ()
    error => raise error
  } noraise {
    _ => fail("malformed source was accepted")
  }
  assert_true(p.state() is Playing)
  assert_eq(p.sample_position(), at)
  assert_eq(p.process(), None)
  assert_eq(p.sample_position(), at + BLOCK.to_double())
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
fn energy(samples : ArrayView[Float], from : Int32, to : Int32) -> Double {
  let mut total = 0.0
  for i in (from * 2)..<(to * 2) {
    total += samples[i].abs().to_double()
  }
  total
}

///|
#cfg(target="native")
async test "a block callback runs after each copy, never for an empty or terminal step" {
  let p = player()
  let cue = compile(p, "s(\"bd\")")
  for (length, blocks) in [(0, 0), (1, 1), (BLOCK, 1), (BLOCK + 1, 2)] {
    let frames = @render.Frames(length.to_int64())
    cue.start()
    let expected = @render.capture(p, frames)
    cue.start()
    let mut calls = 0
    let pcm = @render.capture_with_blocks(p, frames, () => {
      calls += 1
      assert_eq(p.sample_position(), (calls * BLOCK).min(length).to_double())
    })
    assert_eq(calls, blocks)
    assert_eq(pcm.samples, expected.samples)
  }
}

///|
#cfg(target="native")
async test "a host failure stops the player before processing another block" {
  let p = player()
  let cue = compile(p, "s(\"bd\")")
  cue.start()
  try
    @render.capture_with_blocks(p, @render.Frames(512L), () => fail("stop"))
  catch {
    Failure::Failure(_) => ()
    error => raise error
  } noraise {
    _ => fail("the host error must escape the block loop")
  }
  assert_eq(p.sample_position(), BLOCK.to_double())
}

///|
test "prop: offline PCM retains the player's stereo Float samples through the last partial block" {
  @qc.quick_check_fn_error(
    (seed : UInt32) => {
      let size = 16 + (seed % 97U).reinterpret_as_int()
      let length = 2 * size + 1 + (seed / 97U).reinterpret_as_int() % (size - 1)
      let pan_left = seed % 2U == 0U
      let source = if pan_left {
        "note(\"60\").pan(-1)"
      } else {
        "note(\"60\").pan(1)"
      }
      let rendering = player(block_size=size)
      let direct = player(block_size=size)
      let cue = compile(direct, source)
      rendering.compile(@mini.compile(source)).start()
      let samples = @render.capture(
          rendering,
          @render.Frames(length.to_int64()),
        ).samples
      assert_eq(samples.length(), length * 2)
      cue.start()
      let performance = cue.player
      let mut asymmetric = false
      for start = 0; start < length; start = start + size {
        assert_eq(performance.process(), None)
        for i in 0..<@cmp.minimum(size, length - start) {
          let left : Float = direct.output().left[i]
          let right : Float = direct.output().right[i]
          assert_eq(performance.output().left[i], left)
          assert_eq(performance.output().right[i], right)
          assert_eq(samples[2 * (start + i)], left)
          assert_eq(samples[2 * (start + i) + 1], right)
          if (if pan_left {
              left.abs() > right.abs()
            } else {
              right.abs() > left.abs()
            }) {
            asymmetric = true
          }
        }
      }
      asymmetric
    },
    max_success=30,
  )
}

///|
test "a song's end sample, plus a tail, renders its releases and reverb" {
  let song = "song(bpm(90),section(\"a\",3/4,note(\"60\").release(0.3).room(1)),part(\"a1\",\"a\"))"
  let rendering = player()
  let score = compile(rendering, song)
  guard score.score().end() is Some(end_) &&
    rendering.sample_at(score.score(), end_) is Some(end_sample) else {
    fail("expected a song that ends")
  }
  let tail = RATE / 2
  score.start()
  let samples = @render.capture(
      rendering,
      @render.Frames(end_sample + tail.to_int64()),
    ).samples
  assert_true(rendering.state() is Ended)
  assert_eq(rendering.sample_position(), end_sample.to_double())
  let end_frame = end_sample.to_int()
  assert_true(energy(samples, end_frame, end_frame + tail) > 0.0)
}

///|
test "frames are a count that one array of stereo samples holds" {
  let rendering = player()
  for count in [-1L, 1073741824L] {
    assert_true(
      raised(() => ignore(@render.capture(rendering, Frames(count))))
      is Some(@render.CaptureError::InvalidLength(_)),
    )
  }
  let score = compile(rendering, "note(\"60\")")
  score.start()
  assert_eq(@render.capture(rendering, @render.Frames(0L)).frames(), 0)
}

///|
test "capture continues from the next frame and owns its samples" {
  let p = player()
  p.compile(@mini.compile("note(\"C4 E4\").pan(saw)")).start()
  let first = @render.capture(p, @render.Frames(127L))
  let rest = @render.capture(p, @render.Frames(130L))
  assert_eq(p.sample_position(), 257.0)
  assert_eq(rest.frames(), 130)
  assert_eq(rest.sample_rate, RATE)
  p.compile(@mini.compile("s(\"bd\")")).start()
  assert_eq(p.process(), None)
  let control = player()
  control.compile(@mini.compile("note(\"C4 E4\").pan(saw)")).start()
  let whole = @render.capture(control, @render.Frames(257L))
  assert_eq(whole.samples[:254], first.samples)
  assert_eq(whole.samples[254:], rest.samples)
  let wav = @wav.decode(whole.wav())
  assert_eq(wav.channels, 2)
  assert_eq(wav.sample_rate, RATE)
  assert_eq(wav.frame_count(), 257)
  assert_true(wav.source_format is PcmI16)
  let wide = @wav.decode(whole.wav(format=PcmI24))
  assert_true(wide.source_format is PcmI24)
  assert_eq(wide.frame_count(), 257)
}

///|
test "prop: cue renders only on its own player" {
  @qc.quick_check_fn_error(
    (seed : UInt32) => {
      let size = (seed % 128U).reinterpret_as_int() + 1
      let a = player(block_size=size)
      let b = player(block_size=size + 1)
      let cue = compile(a, "note(\"60\")")
      ignore(compile(b, "note(\"64\")"))
      cue.start()
      ignore(@render.capture(cue.player, @render.Frames(1L)))
      assert_eq(a.sample_position(), 1.0)
      assert_true(b.state() is Empty)
      assert_eq(b.sample_position(), 0.0)
      true
    },
    max_success=40,
  )
}

///|
test "prop: a cue leaves its player untouched until started, then plays as restart does" {
  let sources = [
    "note(\"60 [64 67]\").pan(\"0 1\").room(0.5)", "s(\"bd hh sd hh\")", "song(bpm(90),section(\"a\",1,chord(\"C Am\")),part(\"p\",\"a\"))",
  ]
  @qc.quick_check_fn_error(
    (seed : UInt32) => {
      let source = sources[(seed % 3U).reinterpret_as_int()]
      let blocks = (seed / 3U % 6U).reinterpret_as_int() + 1
      let cued = player()
      let cue = compile(cued, source)
      assert_true(cued.state() is Empty)
      assert_eq(cued.sample_position(), 0.0)
      cue.start()
      let restarted = player()
      compile(restarted, source).start()
      for _ in 0..<blocks {
        assert_eq(cued.process(), restarted.process())
        for i in 0..<BLOCK {
          assert_eq(cued.output().left[i], restarted.output().left[i])
          assert_eq(cued.output().right[i], restarted.output().right[i])
        }
      }
      assert_eq(cued.state(), restarted.state())
      true
    },
    max_success=20,
  )
}

///|
test "irregular cuts keep onsets, control timing, playback and tails sample exact" {
  let split = @render.player()
  let whole = @render.player()
  let cuts = [
    1, 2, 125, 7, 194, 99, 321, 0, 127, 129, 2501, 7831, 16153, 2048, 4, 89, 257,
    30102, 1, 1, 1, 255, 512, 10000,
  ]
  let total = cuts.fold(init=0, (sum, n) => sum + n)
  let actual_onsets = FixedArray::make(1024, 0L)
  let expected_onsets = FixedArray::make(1024, 0L)
  let mut recorded = 0
  let mut expected_count = 0
  split.observe_onsets(
    Some((at, _) => {
      actual_onsets[recorded] = at
      recorded += 1
    }),
  )
  whole.observe_onsets(
    Some((at, _) => {
      expected_onsets[expected_count] = at
      expected_count += 1
    }),
  )
  for
    text in [
      "bpm(126.781); note(\"C4*8 E4*4 G4*5\").gain(saw).pan(tri).duck(0.3).delay(0.35).room(0.55) + s(\"bd*4 hh*5 sd\")",
      "bpm(133); note(\"C4*8 E4*4 G4*5\").s(\"piano_c4\").lpf(saw.range(400,2500)).pan(sine).room(0.25)",
      "bpm(121.321); song(section(\"a\",1/3,note(\"63*4\").pan(tri).room(1)),part(\"1\",\"a\")).repeat()",
      "bpm(240); song(section(\"a\",1/7,note(\"63*4\").pan(tri).room(1)),part(\"1\",\"a\"))",
      "bpm(149.123); note(\"60 62 63 65\").s(\"pluck\").fast(80).gain(0.3).pan(saw)",
      "note(\"C4 G4\").fast(375).release(0.02).pan(saw)",
    ] {
    recorded = 0
    expected_count = 0
    split.compile(@mini.compile(text)).start()
    whole.compile(@mini.compile(text)).start()
    let expected = @render.capture(whole, Frames(total.to_int64()))
    let mut pos = 0
    for n in cuts {
      let part = @render.capture(split, Frames(n.to_int64()))
      assert_true(part.samples == expected.samples[pos * 2:(pos + n) * 2])
      pos += n
    }
    assert_eq(split.sample_position(), whole.sample_position())
    assert_eq(split.cycle_position(), whole.cycle_position())
    assert_eq(split.state(), whole.state())
    assert_true(expected_count > 0)
    assert_eq(actual_onsets[:recorded], expected_onsets[:expected_count])
  }
}

///|
test "a partial read shares the clock with manual blocks, pause and restart" {
  let p = @render.player(block_size=73)
  let text = "note(\"C4*4\").pan(saw).gain(sine)"
  let cue = p.compile(@mini.compile(text))
  cue.start()
  let whole = @render.capture(p, Frames(200))
  cue.start()
  assert_eq(p.process(up_to=0), None)
  assert_eq(p.output().length(), 0)
  assert_eq(p.sample_position(), 0.0)
  let first = @render.capture(p, Frames(23))
  assert_eq(p.output().length(), 23)
  assert_true(first.samples == whole.samples[:46])
  p.pause()
  let silence = @render.capture(p, Frames(1))
  assert_true(silence.samples.all(v => v == 0.0))
  assert_eq(p.sample_position(), 23.0)
  p.play()
  assert_eq(p.process(), None)
  assert_eq(p.output().length(), 73)
  for i in 0..<73 {
    assert_eq(p.output().left[i], whole.samples[(i + 23) * 2])
    assert_eq(p.output().right[i], whole.samples[(i + 23) * 2 + 1])
  }
  let rest = @render.capture(p, Frames(104))
  assert_true(rest.samples == whole.samples[192:])
  assert_eq(p.sample_position(), 200.0)
  cue.start()
  assert_true(@render.capture(p, Frames(23)).samples == first.samples)
}

///|
test "the last requested frame controls whether the song has ended" {
  let p = @render.player()
  p
  .compile(
    @mini.compile(
      "bpm(240); song(section(\"a\",1/16,note(\"C4\")),part(\"a1\",\"a\"))",
    ),
  )
  .start()
  ignore(@render.capture(p, Frames(2999)))
  assert_true(p.state() is Playing)
  assert_eq(p.sample_position(), 2999.0)
  ignore(@render.capture(p, Frames(1)))
  assert_true(p.state() is Ended)
  assert_eq(p.sample_position(), 3000.0)
}
