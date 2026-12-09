///|
test "mix adds two buffers sample-wise" {
  let mix = @dsp.Mix()
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=4)
  let dst = @dsp.AudioBuffer(FixedArray::from_array([1.0, 2.0, 3.0, 4.0]))
  let src = @dsp.AudioBuffer(FixedArray::from_array([0.1, 0.2, 0.3, 0.4]))
  mix.process(ctx, dst, src)
  assert_true((dst.get(0) - 1.1).abs() < 0.000001)
  assert_true((dst.get(1) - 2.2).abs() < 0.000001)
  assert_true((dst.get(2) - 3.3).abs() < 0.000001)
  assert_true((dst.get(3) - 4.4).abs() < 0.000001)
}

///|
test "mix with silence is identity" {
  let mix = @dsp.Mix()
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=4)
  let dst = @dsp.AudioBuffer(FixedArray::from_array([1.0, 2.0, 3.0, 4.0]))
  let silent = @dsp.AudioBuffer::filled(4)
  mix.process(ctx, dst, silent)
  assert_true(dst.get(0) == 1.0)
  assert_true(dst.get(3) == 4.0)
}

///|
test "prop: mix is additive" {
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=1)
  @qc.quick_check_fn(
    fn(pair : (UInt32, UInt32)) {
      let a = Float::reinterpret_from_uint(pair.0)
      let b = Float::reinterpret_from_uint(pair.1)
      let mix = @dsp.Mix()
      let dst = @dsp.AudioBuffer::filled(1, init=a)
      let src = @dsp.AudioBuffer::filled(1, init=b)
      mix.process(ctx, dst, src)
      let expected = Float::from_double(a.to_double() + b.to_double())
      let actual = dst.get(0)
      actual.reinterpret_as_uint() == expected.reinterpret_as_uint() ||
      (actual.is_nan() && expected.is_nan())
    },
    max_success=200,
  )
}

///|
test "prop: stereo mean rounds once even for maximum and subnormal samples" {
  @qc.quick_check_fn_error(fn(bits : UInt32) raise {
    for word in [bits, 0x7f7fffffU, 1U] {
      let a = Float::reinterpret_from_uint(word)
      if a.is_finite() {
        assert_eq(@dsp.mixdown_sample(a, a).reinterpret_as_uint(), word)
        assert_eq(@dsp.mixdown_sample(a, -a).reinterpret_as_uint(), 0U)
      }
    }
  })
}
