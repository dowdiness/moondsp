///|
test "tick advances phase continuously" {
  let osc = @dsp.Oscillator()
  let first = osc.tick_sine(
    step=@dsp.PhaseStep::from_hz(440.0, @dsp.SampleRate(48000.0)),
  )
  let second = osc.tick_sine(
    step=@dsp.PhaseStep::from_hz(440.0, @dsp.SampleRate(48000.0)),
  )

  @debug.assert_eq(first, 0.0)
  assert_true(second > first)
  @debug.assert_eq(osc.phase(), 2.0 * 39370533.0 * 0x1.0p-32)
}

///|
test "process fills a block with bounded samples" {
  let osc = @dsp.Oscillator()
  let buffer = @dsp.AudioBuffer::filled(128)

  osc.fill_waveform(
    buffer.mut_view(),
    waveform=@dsp.Waveform::Sine,
    step=@dsp.PhaseStep::from_hz(440.0, @dsp.SampleRate(48000.0)),
  )

  @debug.assert_eq(buffer.length(), 128)
  @debug.assert_eq(buffer.get(0), 0.0)
  assert_true(buffer.any(sample => sample != 0.0))
  assert_true(buffer.all(sample => sample >= -1.0 && sample <= 1.0))
}

///|
test "saw waveform ramps upward from negative values" {
  let osc = @dsp.Oscillator()
  // The middle of its edge.
  assert_eq(
    osc.tick_waveform(
      waveform=@dsp.Waveform::Saw,
      step=@dsp.PhaseStep::from_hz(440.0, @dsp.SampleRate(48000.0)),
    ),
    0.0,
  )

  let first = osc.tick_waveform(
    waveform=@dsp.Waveform::Saw,
    step=@dsp.PhaseStep::from_hz(440.0, @dsp.SampleRate(48000.0)),
  )
  let second = osc.tick_waveform(
    waveform=@dsp.Waveform::Saw,
    step=@dsp.PhaseStep::from_hz(440.0, @dsp.SampleRate(48000.0)),
  )
  let third = osc.tick_waveform(
    waveform=@dsp.Waveform::Saw,
    step=@dsp.PhaseStep::from_hz(440.0, @dsp.SampleRate(48000.0)),
  )

  assert_true(first < second)
  assert_true(second < third)
  assert_true(first >= -1.0 && third < -0.9)
}

///|
test "square waveform is at a level between its edges" {
  let osc = @dsp.Oscillator()
  let buffer = @dsp.AudioBuffer::filled(8)

  osc.fill_waveform(
    buffer.mut_view(),
    waveform=@dsp.Waveform::Square,
    step=@dsp.PhaseStep::from_hz(440.0, @dsp.SampleRate(48000.0)),
  )

  // The middle of its edge, then the first half turn.
  assert_eq(buffer.get(0), 0.0)
  for i in 1..<8 {
    assert_eq(buffer.get(i), 1.0)
  }
}

///|
test "triangle waveform stays bounded and changes smoothly" {
  let osc = @dsp.Oscillator()
  let buffer = @dsp.AudioBuffer::filled(8)

  osc.fill_waveform(
    buffer.mut_view(),
    waveform=@dsp.Waveform::Triangle,
    step=@dsp.PhaseStep::from_hz(440.0, @dsp.SampleRate(48000.0)),
  )

  assert_true(buffer.all(sample => sample >= -1.0 && sample <= 1.0))
  assert_true((buffer.get(1) - buffer.get(0)).abs() < 0.1)
  assert_true((buffer.get(2) - buffer.get(1)).abs() < 0.1)
}

///|
test "audio buffer initializes and mutates samples" {
  let buffer = @dsp.AudioBuffer::filled(4, init=0.25)

  @debug.assert_eq(buffer.length(), 4)
  @debug.assert_eq(buffer.get(0), 0.25)
  @debug.assert_eq(buffer.get(3), 0.25)

  buffer.set(1, -0.5)
  buffer.fill(0.75)

  @debug.assert_eq(buffer.get(0), 0.75)
  @debug.assert_eq(buffer.get(1), 0.75)
  @debug.assert_eq(buffer.get(3), 0.75)
}

///|
test "audio buffer adopt shares storage with source array" {
  let samples : FixedArray[Float] = FixedArray::make(4, 0.0)
  let buffer = @dsp.AudioBuffer::wrap(samples)

  // buffer-to-source: writes via buf.set propagate to the source array
  buffer.set(2, 0.5)
  @debug.assert_eq(samples[2], 0.5)

  // source-to-buffer: writes through the source handle appear in the buffer
  samples[1] = -0.25
  @debug.assert_eq(buffer.get(1), -0.25)
}

///|
test "audio buffer new does not share storage with source array" {
  let samples : FixedArray[Float] = FixedArray::make(4, 0.0)
  let buffer = @dsp.AudioBuffer::copy_of(samples)

  // source-to-buffer: mutating the source must NOT affect the buffer
  samples[0] = 0.75
  @debug.assert_eq(buffer.get(0), 0.0)

  // buffer-to-source: writes via buf.set must NOT affect the source
  buffer.set(1, -0.25)
  @debug.assert_eq(samples[1], 0.0)
}

///|
test "mix sums two buffers in place" {
  let output = @dsp.AudioBuffer::copy_of(make_mix_output_samples())
  let input = @dsp.AudioBuffer::copy_of(make_mix_input_samples())

  output.mix_from(input.view())

  @debug.assert_eq(output.get(0), 0.35)
  @debug.assert_eq(output.get(1), -0.3)
  @debug.assert_eq(output.get(2), 0.75)
  @debug.assert_eq(output.get(3), -0.375)
}

///|
test "mix does not implicitly clip summed output" {
  let output = @dsp.AudioBuffer::copy_of(make_mix_hot_output_samples())
  let input = @dsp.AudioBuffer::copy_of(make_mix_hot_input_samples())

  output.mix_from(input.view())

  @debug.assert_eq(output.get(0), 1.25)
  @debug.assert_eq(output.get(1), -1.3)
}

///|
fn make_mix_output_samples() -> FixedArray[Float] {
  let samples : FixedArray[Float] = FixedArray::make(4, 0.0)
  samples[0] = 0.25
  samples[1] = -0.5
  samples[2] = 0.5
  samples[3] = -0.25
  samples
}

///|
fn make_mix_input_samples() -> FixedArray[Float] {
  let samples : FixedArray[Float] = FixedArray::make(4, 0.0)
  samples[0] = 0.1
  samples[1] = 0.2
  samples[2] = 0.25
  samples[3] = -0.125
  samples
}

///|
fn make_mix_hot_output_samples() -> FixedArray[Float] {
  let samples : FixedArray[Float] = FixedArray::make(2, 0.0)
  samples[0] = 0.75
  samples[1] = -0.8
  samples
}

///|
fn make_mix_hot_input_samples() -> FixedArray[Float] {
  let samples : FixedArray[Float] = FixedArray::make(2, 0.0)
  samples[0] = 0.5
  samples[1] = -0.5
  samples
}

///|
test "noise is deterministic from a seed" {
  let first = @dsp.Noise(12345U)
  let second = @dsp.Noise(12345U)

  @debug.assert_eq(first.tick(), second.tick())
  @debug.assert_eq(first.tick(), second.tick())
  @debug.assert_eq(first.tick(), second.tick())
}

///|
test "noise reset reproduces the same sequence" {
  let noise = @dsp.Noise(99U)
  let first = noise.tick()
  let second = noise.tick()

  noise.reset(99U)

  @debug.assert_eq(noise.tick(), first)
  @debug.assert_eq(noise.tick(), second)
}

///|
test "noise process fills a block with bounded samples" {
  let noise = @dsp.Noise(7U)
  let buffer = @dsp.AudioBuffer::filled(128)

  noise.fill(buffer.mut_view())

  @debug.assert_eq(buffer.length(), 128)
  assert_true(buffer.any(sample => sample != 0.0))
  assert_true(buffer.all(sample => sample >= -1.0 && sample <= 1.0))
}

///|
test "adsr attack reaches full scale then enters decay" {
  let env = envelope(1, 10, 0.5, 10)
  env.gate_on()

  @debug.assert_eq(env.tick(), 1.0)
  assert_true(env.stage() is @dsp.EnvStage::Decay)
}

///|
test "adsr decay settles at sustain level" {
  let env = envelope(0, 2, 0.25, 10)
  env.gate_on()
  ignore(env.tick())

  let first_decay = env.tick()
  let second_decay = env.tick()

  assert_true(first_decay < 1.0)
  @debug.assert_eq(second_decay, 0.25)
  assert_true(env.stage() is @dsp.EnvStage::Sustain)
}

///|
test "adsr release falls from the current level to idle" {
  let env = envelope(0, 0, 0.5, 2)
  env.gate_on()
  @debug.assert_eq(env.tick(), 0.5)
  env.gate_off()

  @debug.assert_eq(env.tick(), 0.25)
  @debug.assert_eq(env.tick(), 0.0)
  assert_true(env.stage() is @dsp.EnvStage::Idle)
}

///|
test "adsr process fills a block of envelope values" {
  let env = envelope(0, 0, 0.75, 10)
  let buffer = @dsp.AudioBuffer::filled(4)

  env.gate_on()
  env.fill(buffer.mut_view())

  @debug.assert_eq(buffer.get(0), 0.75)
  @debug.assert_eq(buffer.get(1), 0.75)
  @debug.assert_eq(buffer.get(2), 0.75)
  @debug.assert_eq(buffer.get(3), 0.75)
}

///|
test "delay line outputs samples after the configured delay" {
  let delay = delay_line(4, 2)

  @debug.assert_eq(delay.tick(1.0), 0.0)
  @debug.assert_eq(delay.tick(2.0), 0.0)
  @debug.assert_eq(delay.tick(3.0), 1.0)
  @debug.assert_eq(delay.tick(4.0), 2.0)
}

///|
test "zero-delay line passes input through immediately" {
  let delay = delay_line(4, 0)

  @debug.assert_eq(delay.tick(0.25), 0.25)
  @debug.assert_eq(delay.tick(-0.5), -0.5)
}

///|
test "delay line wraps around its circular buffer" {
  let delay = delay_line(3, 3)

  @debug.assert_eq(delay.tick(1.0), 0.0)
  @debug.assert_eq(delay.tick(2.0), 0.0)
  @debug.assert_eq(delay.tick(3.0), 0.0)
  @debug.assert_eq(delay.tick(4.0), 1.0)
  @debug.assert_eq(delay.tick(5.0), 2.0)
}

///|
test "delay line recirculates echoes when feedback is enabled" {
  let delay = delay_line(4, 2, feedback=0.5)

  @debug.assert_eq(delay.tick(1.0), 0.0)
  @debug.assert_eq(delay.tick(0.0), 0.0)
  @debug.assert_eq(delay.tick(0.0), 1.0)
  @debug.assert_eq(delay.tick(0.0), 0.0)
  @debug.assert_eq(delay.tick(0.0), 0.5)
  @debug.assert_eq(delay.tick(0.0), 0.0)
}

///|
test "StereoBuffer rejects mismatched channel lengths" {
  let left = @dsp.AudioBuffer::filled(4)
  let right = @dsp.AudioBuffer::filled(8)
  let mismatched : Result[@dsp.StereoBuffer, @dsp.DspValueError] = Ok(
    @dsp.StereoBuffer(left~, right~),
  ) catch {
    e => Err(e)
  }
  assert_true(mismatched is Err(@dsp.ChannelLengthMismatch(4, 8)))
  let matched = @dsp.StereoBuffer(
    left=@dsp.AudioBuffer::filled(4),
    right=@dsp.AudioBuffer::filled(4),
  )
  assert_eq(matched.length(), 4)
}
