///|
fn render_vib_blocks(
  score : String,
  blocks~ : Int32 = 24,
  block_size~ : Int32 = 128,
  samples? : @moondsp.SampleStore,
) -> Array[Float] raise {
  let player = test_player(block_size~, samples?)
  player.compile(@mini.compile(score)).start()
  let out : Array[Float] = []
  for _ in 0..<blocks {
    ignore(player.process())
    let view = player.output()
    for i in 0..<block_size {
      out.push(view.left[i])
    }
  }
  out
}

///|
fn vib_max_abs_diff(a : Array[Float], b : Array[Float]) -> Double {
  let mut m = 0.0
  let n = a.length().min(b.length())
  for i in 0..<n {
    let d = (a[i] - b[i]).to_double().abs()
    if d > m {
      m = d
    }
  }
  m
}

///|
test "vib(0) matches unmodulated synth bit-for-bit" {
  let dry_synth = render_vib_blocks("bpm(120); note(\"C4\").s(\"sawtooth\")")
  let zero_synth = render_vib_blocks(
    "bpm(120); note(\"C4\").s(\"sawtooth\").vib(0)",
  )
  assert_eq(vib_max_abs_diff(dry_synth, zero_synth), 0.0)
}

///|
test "vib modulates synth and continuous LFO depth" {
  let dry_synth = render_vib_blocks("bpm(120); note(\"C4\").s(\"sawtooth\")")
  let wet_synth = render_vib_blocks(
    "bpm(120); note(\"C4\").s(\"sawtooth\").vib(1.0, 6)",
  )
  assert_true(vib_max_abs_diff(dry_synth, wet_synth) > 0.05)

  let dry_tri = render_vib_blocks("bpm(120); note(\"C4\").s(\"triangle\")")
  let lfo_vib = render_vib_blocks(
    "bpm(120); note(\"C4\").s(\"triangle\").vib(sine.range(0.5, 2.0).slow(2), 6)",
  )
  assert_true(vib_max_abs_diff(dry_tri, lfo_vib) > 0.05)
}

///|
test "vib modulates sampler voice via SamplePlayer::fill_modulated" {
  let store = @moondsp.SampleStore(
    max_entries=@palette.SAMPLE_ENTRIES,
    max_frames=FrameCount(4096),
    capacity=ScalarCount(8192),
  )
  let pcm = FixedArray::makei(4096, i => {
    Float::from_double((i % 64).to_double() / 32.0 - 1.0)
  })
  let id = 0
  assert_eq(
    store.register(
      layout=Mono,
      id~,
      pcm,
      root_pitch=@moondsp.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  let dry = render_vib_blocks(
    "bpm(120); note(\"C4\").s(\"ping\")",
    samples=store,
  )
  let zero = render_vib_blocks(
    "bpm(120); note(\"C4\").s(\"ping\").vib(0)",
    samples=store,
  )
  assert_eq(vib_max_abs_diff(dry, zero), 0.0)

  let wet = render_vib_blocks(
    "bpm(120); note(\"C4\").s(\"ping\").vib(2.0, 6)",
    samples=store,
  )
  assert_true(vib_max_abs_diff(dry, wet) > 0.01)
}
