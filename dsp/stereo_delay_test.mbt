///|
fn stereo_delay_test_context(block_size~ : Int32 = 64) -> @dsp.DspContext raise {
  DspContext(sample_rate=@dsp.SampleRate(1000.0), block_size~)
}

///|
test "StereoDelay impulse response appears at exact sample offset and decays by feedback" {
  let context = stereo_delay_test_context(block_size=64)
  let delay = @dsp.StereoDelay(@dsp.SampleRate(1000.0), max_delay_seconds=1.0)
  delay.set_delay_samples(10)
  delay.set_feedback(0.5)
  let left_in = context.make_buffer()
  let right_in = context.make_buffer()
  let left_out = context.make_buffer()
  let right_out = context.make_buffer()
  left_in.set(0, 1.0)
  right_in.set(0, 0.8)
  delay.process(
    context,
    input=@dsp.StereoBuffer(left=left_in, right=right_in),
    output=@dsp.StereoBuffer(left=left_out, right=right_out),
  )
  // Wet-only: sample 0 is silent, first echo at sample 10, repeats at 20, 30...
  for i in 0..<10 {
    assert_eq(left_out.get(i).to_double(), 0.0)
    assert_eq(right_out.get(i).to_double(), 0.0)
  }
  assert_true((left_out.get(10).to_double() - 1.0).abs() < 1.0e-5)
  assert_true((right_out.get(10).to_double() - 0.8).abs() < 1.0e-5)
  assert_true((left_out.get(20).to_double() - 0.5).abs() < 1.0e-5)
  assert_true((right_out.get(20).to_double() - 0.4).abs() < 1.0e-5)
  assert_true((left_out.get(30).to_double() - 0.25).abs() < 1.0e-5)
  assert_true((right_out.get(30).to_double() - 0.2).abs() < 1.0e-5)
  // Non-echo indices remain silent.
  assert_eq(left_out.get(11).to_double(), 0.0)
  assert_eq(left_out.get(19).to_double(), 0.0)
}

///|
test "StereoDelay reset clears audible echo tail" {
  let context = stereo_delay_test_context(block_size=16)
  let delay = @dsp.StereoDelay(@dsp.SampleRate(1000.0), max_delay_seconds=1.0)
  delay.set_delay_samples(10)
  delay.set_feedback(0.7)
  let left_in = context.make_buffer()
  let right_in = context.make_buffer()
  let left_out = context.make_buffer()
  let right_out = context.make_buffer()
  left_in.set(0, 1.0)
  right_in.set(0, 1.0)
  delay.process(
    context,
    input=@dsp.StereoBuffer(left=left_in, right=right_in),
    output=@dsp.StereoBuffer(left=left_out, right=right_out),
  )
  assert_true(left_out.get(10).to_double() > 0.9)
  delay.reset()
  left_in.fill(0.0)
  right_in.fill(0.0)
  delay.process(
    context,
    input=@dsp.StereoBuffer(left=left_in, right=right_in),
    output=@dsp.StereoBuffer(left=left_out, right=right_out),
  )
  for i in 0..<16 {
    assert_eq(left_out.get(i).to_double(), 0.0)
    assert_eq(right_out.get(i).to_double(), 0.0)
  }
}

///|
test "StereoDelay clamps delay samples and feedback safely" {
  let delay = @dsp.StereoDelay(@dsp.SampleRate(1000.0), max_delay_seconds=0.5)
  assert_eq(delay.max_delay_samples(), 500)
  delay.set_delay_samples(0)
  assert_eq(delay.delay_samples(), 1)
  delay.set_delay_samples(-100)
  assert_eq(delay.delay_samples(), 1)
  delay.set_delay_samples(9999)
  assert_eq(delay.delay_samples(), 500)
  delay.set_feedback(-0.5)
  assert_eq(delay.feedback(), 0.0)
  delay.set_feedback(0.99)
  assert_eq(delay.feedback(), 0.95)
  delay.set_feedback(0.0 / 0.0)
  assert_eq(delay.feedback(), 0.0)
  delay.set_feedback(1.0 / 0.0)
  assert_eq(delay.feedback(), 0.0)
  delay.set_feedback(0.6)
  assert_eq(delay.feedback(), 0.6)
}

///|
test "StereoDelay rejects capacities exceeding 1,048,576 samples" {
  let ok_result : Result[@dsp.StereoDelay, @dsp.DspValueError] = Ok(
    @dsp.StereoDelay(@dsp.SampleRate(48000.0)),
  ) catch {
    e => Err(e)
  }
  assert_true(ok_result is Ok(_))
  let too_large : Result[@dsp.StereoDelay, @dsp.DspValueError] = Ok(
    @dsp.StereoDelay(@dsp.SampleRate(300000.0), max_delay_seconds=4.0),
  ) catch {
    e => Err(e)
  }
  assert_true(too_large is Err(@dsp.InvalidDelayTime(_)))
}

///|
test "StereoDelay::process sanitizes non-finite input and resets delay state" {
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(1000.0), block_size=4)
  let delay = @dsp.StereoDelay(@dsp.SampleRate(1000.0), max_delay_seconds=0.1)
  delay.set_delay_samples(2)
  delay.set_feedback(0.5)
  let in_l = @dsp.AudioBuffer::filled(4)
  let in_r = @dsp.AudioBuffer::filled(4)
  let out_l = @dsp.AudioBuffer::filled(4)
  let out_r = @dsp.AudioBuffer::filled(4)
  // Prime with an impulse at sample 0, then inject NaN at sample 1.
  in_l.set(0, 1.0)
  in_r.set(0, 1.0)
  in_l.set(1, Float::from_double(@double.not_a_number))
  in_r.set(1, Float::from_double(@double.infinity))
  delay.process(
    ctx,
    input=@dsp.StereoBuffer(left=in_l, right=in_r),
    output=@dsp.StereoBuffer(left=out_l, right=out_r),
  )
  for i in 0..<4 {
    assert_true(@dsp.is_finite(out_l.get(i).to_double()))
    assert_true(@dsp.is_finite(out_r.get(i).to_double()))
  }
  // Because sample 1 reset the delay line, sample 2 must be silence (0.0), not the prior impulse.
  assert_eq(out_l.get(1), (0.0 : Float))
  assert_eq(out_r.get(1), (0.0 : Float))
  assert_eq(out_l.get(2), (0.0 : Float))
  assert_eq(out_r.get(2), (0.0 : Float))
}

///|
test "StereoDelay rejects non-positive or non-finite max_delay_seconds with InvalidDelayTime" {
  let zero_delay : Result[@dsp.StereoDelay, @dsp.DspValueError] = Ok(
    @dsp.StereoDelay(@dsp.SampleRate(48000.0), max_delay_seconds=0.0),
  ) catch {
    e => Err(e)
  }
  assert_true(zero_delay is Err(@dsp.InvalidDelayTime(_)))
  let nan_delay : Result[@dsp.StereoDelay, @dsp.DspValueError] = Ok(
    @dsp.StereoDelay(
      @dsp.SampleRate(48000.0),
      max_delay_seconds=@double.not_a_number,
    ),
  ) catch {
    e => Err(e)
  }
  assert_true(nan_delay is Err(@dsp.InvalidDelayTime(_)))
}
