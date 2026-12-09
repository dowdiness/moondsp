///|
test "DelayLine flushes denormals before writing back to its Float feedback buffer" {
  let delay = StereoDelay(SampleRate(1000.0), max_delay_seconds=0.1)
  delay.set_delay_samples(1)
  delay.set_feedback(0.95)
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=1)
  let input = ctx.make_stereo_buffer()
  let output = ctx.make_stereo_buffer()
  input.fill(1.0)
  delay.process(ctx, input~, output~)
  input.fill(0.0)
  for _ in 0..<3000 {
    delay.process(ctx, input~, output~)
  }
  assert_eq(output.left().get(0).to_double(), 0.0)
  assert_eq(output.right().get(0).to_double(), 0.0)
  for i in 0..<delay.left.buffer.length() {
    assert_eq(delay.left.buffer[i].to_double(), 0.0)
    assert_eq(delay.right.buffer[i].to_double(), 0.0)
  }
}

///|
test "StereoDelay::process_range preserves echoes across mid-block delay changes" {
  // Sample 0: impulse with delay 2; sample 4: delay changes from 2 to 8.
  // Both block size 4 and split block size 8 must echo at sample 2 and sample 8.
  let delay_small = StereoDelay(SampleRate(1000.0), max_delay_seconds=0.1)
  let delay_large = StereoDelay(SampleRate(1000.0), max_delay_seconds=0.1)
  delay_small.set_delay_samples(2)
  delay_small.set_feedback(0.5)
  delay_large.set_delay_samples(2)
  delay_large.set_feedback(0.5)

  let input = StereoBuffer::filled(16)
  input.left().set(0, 1.0)
  input.right().set(0, 1.0)

  let out_small = StereoBuffer::filled(16)
  delay_small.process_range(input~, output=out_small, start=0, count=4)
  delay_small.set_delay_samples(8)
  delay_small.process_range(input~, output=out_small, start=4, count=4)
  delay_small.process_range(input~, output=out_small, start=8, count=8)

  let out_large = StereoBuffer::filled(16)
  delay_large.process_range(input~, output=out_large, start=0, count=4)
  delay_large.set_delay_samples(8)
  delay_large.process_range(input~, output=out_large, start=4, count=4)
  delay_large.process_range(input~, output=out_large, start=8, count=8)

  assert_true(out_small.left().get(2).to_double() > 0.5)
  assert_true(out_small.left().get(8).to_double() > 0.1)
  for i in 0..<16 {
    assert_eq(out_small.left().get(i), out_large.left().get(i))
    assert_eq(out_small.right().get(i), out_large.right().get(i))
  }
}
