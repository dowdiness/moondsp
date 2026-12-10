///|
test "sanitize_buffer: clean buffer returns 0" {
  let buf = @dsp.AudioBuffer::filled(4)
  buf.set(0, 0.5)
  buf.set(1, -0.3)
  buf.set(2, 1.0)
  buf.set(3, 0.0)
  let count = @dsp.sanitize_buffer(buf.mut_view())
  @debug.assert_eq(count, 0)
  @debug.assert_eq(buf.get(0), 0.5)
  @debug.assert_eq(buf.get(3), 0.0)
}

///|
test "sanitize_buffer: NaN replaced with 0.0" {
  let samples : FixedArray[Float] = FixedArray::make(4, 0.0)
  let buf = @dsp.AudioBuffer::adopt(samples)
  samples[0] = 0.5
  samples[1] = Float::from_double(@double.not_a_number)
  samples[2] = Float::from_double(@double.not_a_number)
  samples[3] = 0.5
  let count = @dsp.sanitize_buffer(buf.mut_view())
  @debug.assert_eq(count, 2)
  @debug.assert_eq(buf.get(0), 0.5)
  @debug.assert_eq(buf.get(1), 0.0)
  @debug.assert_eq(buf.get(2), 0.0)
  @debug.assert_eq(buf.get(3), 0.5)
}

///|
test "sanitize_buffer: +Inf and -Inf replaced" {
  let samples : FixedArray[Float] = FixedArray::make(4, 0.0)
  let buf = @dsp.AudioBuffer::adopt(samples)
  samples[0] = Float::from_double(@double.infinity)
  samples[1] = Float::from_double(@double.neg_infinity)
  samples[2] = 0.5
  samples[3] = Float::from_double(@double.not_a_number)
  let count = @dsp.sanitize_buffer(buf.mut_view())
  @debug.assert_eq(count, 3)
  @debug.assert_eq(buf.get(0), 0.0)
  @debug.assert_eq(buf.get(1), 0.0)
  @debug.assert_eq(buf.get(2), 0.5)
  @debug.assert_eq(buf.get(3), 0.0)
}

///|
test "sanitize_buffer: partial slice sanitizes only the slice" {
  let samples : FixedArray[Float] = FixedArray::make(2, 0.0)
  let buf = @dsp.AudioBuffer::adopt(samples)
  samples[0] = Float::from_double(@double.not_a_number)
  samples[1] = 0.5
  let count = @dsp.sanitize_buffer(buf.mut_view(end=1))
  @debug.assert_eq(count, 1)
  @debug.assert_eq(buf.get(0), 0.0)
  @debug.assert_eq(buf.get(1), 0.5)
}

///|
test "sanitize_buffer: zero sample_count returns 0" {
  let samples : FixedArray[Float] = FixedArray::make(4, 0.0)
  let buf = @dsp.AudioBuffer::adopt(samples)
  samples[0] = Float::from_double(@double.not_a_number)
  let count = @dsp.sanitize_buffer(buf.mut_view(end=0))
  @debug.assert_eq(count, 0)
  assert_true(buf.get(0).is_nan())
}

///|
test "sanitize_buffer: idempotent — sanitized buffer returns 0" {
  let samples : FixedArray[Float] = FixedArray::make(4, 0.0)
  let buf = @dsp.AudioBuffer::adopt(samples)
  samples[0] = Float::from_double(@double.not_a_number)
  samples[1] = Float::from_double(@double.infinity)
  let first = @dsp.sanitize_buffer(buf.mut_view())
  @debug.assert_eq(first, 2)
  let second = @dsp.sanitize_buffer(buf.mut_view())
  @debug.assert_eq(second, 0)
}
