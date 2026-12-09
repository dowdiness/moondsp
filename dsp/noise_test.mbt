///|
test "noise is deterministic given same seed" {
  let noise1 = @dsp.Noise(42U)
  let noise2 = @dsp.Noise(42U)
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=8)
  let buf1 = @dsp.AudioBuffer::filled(8)
  let buf2 = @dsp.AudioBuffer::filled(8)
  noise1.process(ctx, buf1)
  noise2.process(ctx, buf2)
  for i = 0; i < 8; i = i + 1 {
    assert_true(buf1.get(i) == buf2.get(i))
  }
}

///|
test "different seeds produce different sequences" {
  let noise1 = @dsp.Noise(1U)
  let noise2 = @dsp.Noise(2U)
  let differs = for _i in 0..<16 {
    if noise1.tick() != noise2.tick() {
      break true
    }
  } nobreak {
    false
  }
  assert_true(differs)
}

///|
test "noise reset reproduces original sequence" {
  let noise = @dsp.Noise(42U)
  let first = noise.tick()
  let second = noise.tick()
  noise.reset(42U)
  assert_true(noise.tick() == first)
  assert_true(noise.tick() == second)
}

///|
test "prop: noise output in [-1, 1]" {
  @qc.quick_check_fn(
    fn(raw_seed : UInt32) {
      let seed = if raw_seed == 0U { 1U } else { raw_seed }
      let noise = @dsp.Noise(seed)
      for i = 0; i < 256; i = i + 1 {
        let sample = noise.tick()
        if sample < -1.0 || sample > 1.0 {
          return false
        }
      }
      true
    },
    max_success=100,
  )
}

///|
test "prop: noise rounds once after centering the RNG word" {
  @qc.quick_check_fn_error((seed : UInt32) => {
    let noise = @dsp.Noise(seed)
    for _ in 0..<32 {
      let sample : Float = noise.tick()
      let reference = noise.seed().to_double() / 2147483648.0 - 1.0
      assert_eq(sample, Float::from_double(reference))
    }
  })
}
