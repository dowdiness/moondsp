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
  let input = context.make_stereo_buffer()
  let output = context.make_stereo_buffer()
  let left_out = output.left()
  let right_out = output.right()
  input.left().set(0, 1.0)
  input.right().set(0, 0.8)
  delay.process(context, input~, output~)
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
  let input = context.make_stereo_buffer()
  let output = context.make_stereo_buffer()
  let left_out = output.left()
  let right_out = output.right()
  input.fill(1.0)
  delay.process(context, input~, output~)
  assert_true(left_out.get(10).to_double() > 0.9)
  delay.reset()
  input.fill(0.0)
  delay.process(context, input~, output~)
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
  let input = ctx.make_stereo_buffer()
  let output = ctx.make_stereo_buffer()
  let out_l = output.left()
  let out_r = output.right()
  // Prime with an impulse at sample 0, then inject NaN at sample 1.
  input.left().set(0, 1.0)
  input.right().set(0, 1.0)
  input.left().set(1, Float::from_double(@double.not_a_number))
  input.right().set(1, Float::from_double(@double.infinity))
  delay.process(ctx, input~, output~)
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
