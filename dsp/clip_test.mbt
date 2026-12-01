///|
test "clip clamps values exceeding threshold" {
  let clip = @dsp.Clip()
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=4)
  let buf = @dsp.AudioBuffer(FixedArray::from_array([2.0, -2.0, 0.5, -0.3]))
  clip.process(context=ctx, buffer=buf, threshold=0.5)
  assert_true(buf.get(0) == 0.5)
  assert_true(buf.get(1) == -0.5)
  assert_true(buf.get(2) == 0.5)
  assert_true(buf.get(3) == -0.3)
}

///|
test "clip with threshold 1.0 clamps to standard range" {
  let clip = @dsp.Clip()
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=2)
  let buf = @dsp.AudioBuffer(FixedArray::from_array([1.5, -1.5]))
  clip.process(context=ctx, buffer=buf, threshold=1.0)
  assert_true(buf.get(0) == 1.0)
  assert_true(buf.get(1) == -1.0)
}

///|
test "clip with zero threshold produces silence" {
  let clip = @dsp.Clip()
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=4)
  let buf = @dsp.AudioBuffer::filled(4, init=0.5)
  clip.process(context=ctx, buffer=buf, threshold=0.0)
  for i = 0; i < 4; i = i + 1 {
    assert_true(buf.get(i) == 0.0)
  }
}

///|
test "prop: clip output within threshold" {
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=1)
  @qc.quick_check_fn(
    fn(pair : (Double, Double)) {
      let (input, raw_threshold) = pair
      if input.is_nan() ||
        input.is_inf() ||
        raw_threshold.is_nan() ||
        raw_threshold.is_inf() {
        return true
      }
      let threshold = raw_threshold.abs()
      let clip = @dsp.Clip()
      let buf = @dsp.AudioBuffer::filled(1, init=input)
      clip.process(context=ctx, buffer=buf, threshold~)
      let out = buf.get(0)
      out >= -threshold && out <= threshold
    },
    max_success=200,
  )
}
