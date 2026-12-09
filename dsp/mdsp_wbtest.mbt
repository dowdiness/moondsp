///|
test "reset rewinds phase to zero" {
  let osc = Oscillator()

  ignore(osc.tick(step=PhaseStep(440.0, SampleRate(48000.0))))
  ignore(osc.tick(step=PhaseStep(440.0, SampleRate(48000.0))))
  assert_true(osc.phase() > 0.0)

  osc.reset()

  assert_eq(osc.phase(), 0.0)
  assert_eq(osc.tick(step=PhaseStep(440.0, SampleRate(48000.0))), 0.0)
}

///|
test "process_waveform respects context block size" {
  let osc = Oscillator()
  let context = DspContext(sample_rate=SampleRate(48000.0), block_size=2)
  let buffer = AudioBuffer::filled(4, init=1.0)

  osc.process_waveform(
    context~,
    output=buffer,
    waveform=Waveform::Saw,
    step=PhaseStep(440.0, context.sample_rate()),
  )

  assert_true(buffer.get(0) != 1.0)
  assert_true(buffer.get(1) != 1.0)
  assert_eq(buffer.get(2), 0.0)
  assert_eq(buffer.get(3), 0.0)
}

///|
test "waveform selection preserves shared phase progression" {
  let osc = Oscillator()

  ignore(
    osc.tick_waveform(
      waveform=Waveform::Saw,
      step=PhaseStep(440.0, SampleRate(48000.0)),
    ),
  )
  let phase_after_saw = osc.phase()
  ignore(
    osc.tick_waveform(
      waveform=Waveform::Triangle,
      step=PhaseStep(440.0, SampleRate(48000.0)),
    ),
  )

  assert_true(phase_after_saw > 0.0)
  assert_eq(osc.phase(), 880.0 / 48000.0)
}

///|
test "process respects context block size" {
  let osc = Oscillator()
  let context = DspContext(sample_rate=SampleRate(48000.0), block_size=2)
  let buffer = AudioBuffer::filled(4, init=1.0)

  osc.process(
    context~,
    output=buffer,
    step=PhaseStep(440.0, context.sample_rate()),
  )

  assert_eq(buffer.get(0), 0.0)
  assert_true(buffer.get(1) != 0.0)
  assert_eq(buffer.get(2), 0.0)
  assert_eq(buffer.get(3), 0.0)
}

///|
test "mix respects context block size" {
  let mix = Mix()
  let context = DspContext(sample_rate=SampleRate(48000.0), block_size=2)
  let output = AudioBuffer(make_mix_output_samples_wb())
  let input = AudioBuffer(make_mix_input_samples_wb())

  mix.process(context, output, input)

  assert_eq(output.get(0), 0.35)
  assert_eq(output.get(1), -0.3)
  assert_eq(output.get(2), 0.0)
  assert_eq(output.get(3), 0.0)
}

///|
test "mix stops at the shorter input length" {
  let mix = Mix()
  let context = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let output = AudioBuffer(make_mix_output_samples_wb())
  let input = AudioBuffer(make_short_mix_input_samples_wb())

  mix.process(context, output, input)

  assert_eq(output.get(0), 0.35)
  assert_eq(output.get(1), -0.3)
  assert_eq(output.get(2), 0.0)
  assert_eq(output.get(3), 0.0)
}

///|
fn make_mix_output_samples_wb() -> FixedArray[Float] {
  let samples : FixedArray[Float] = FixedArray::make(4, 0.0)
  samples[0] = 0.25
  samples[1] = -0.5
  samples[2] = 0.5
  samples[3] = -0.25
  samples
}

///|
fn make_mix_input_samples_wb() -> FixedArray[Float] {
  let samples : FixedArray[Float] = FixedArray::make(4, 0.0)
  samples[0] = 0.1
  samples[1] = 0.2
  samples[2] = 0.25
  samples[3] = -0.125
  samples
}

///|
fn make_short_mix_input_samples_wb() -> FixedArray[Float] {
  let samples : FixedArray[Float] = FixedArray::make(2, 0.0)
  samples[0] = 0.1
  samples[1] = 0.2
  samples
}

///|
test "noise normalizes zero seed to a usable internal state" {
  let noise = Noise(0U)

  assert_true(noise.seed() != 0U)
  assert_true(noise.tick() >= -1.0)
}

///|
test "noise respects context block size and zeros the tail" {
  let noise = Noise(17U)
  let context = DspContext(sample_rate=SampleRate(48000.0), block_size=2)
  let buffer = AudioBuffer::filled(4, init=1.0)

  noise.process(context, buffer)

  assert_true(buffer.get(0) != 0.0)
  assert_true(buffer.get(1) != 0.0)
  assert_eq(buffer.get(2), 0.0)
  assert_eq(buffer.get(3), 0.0)
}

///|
test "adsr zero times transition immediately" {
  let env = Adsr(
    attack=StageLength(0.0, SampleRate(1.0)),
    decay=StageLength(0.0, SampleRate(1.0)),
    sustain=SustainLevel(0.25),
    release=StageLength(0.0, SampleRate(1.0)),
  )
  env.gate_on()
  assert_eq(env.tick(), 0.25)
  assert_true(env.stage() is EnvStage::Sustain)

  env.gate_off()
  assert_eq(env.tick(), 0.0)
  assert_true(env.stage() is EnvStage::Idle)
}

///|
test "adsr process respects context block size" {
  let env = Adsr(
    attack=StageLength(0.0, SampleRate(1.0)),
    decay=StageLength(0.0, SampleRate(1.0)),
    sustain=SustainLevel(0.5),
    release=StageLength(10.0, SampleRate(1.0)),
  )
  let context = DspContext(sample_rate=SampleRate(1000.0), block_size=2)
  let buffer = AudioBuffer::filled(4, init=1.0)

  env.gate_on()
  env.process(context, buffer)

  assert_eq(buffer.get(0), 0.5)
  assert_eq(buffer.get(1), 0.5)
  assert_eq(buffer.get(2), 0.0)
  assert_eq(buffer.get(3), 0.0)
}

///|
test "adsr zero-sample process preserves state" {
  let env = Adsr(
    attack=StageLength(10.0, SampleRate(1.0)),
    decay=StageLength(10.0, SampleRate(1.0)),
    sustain=SustainLevel(0.5),
    release=StageLength(10.0, SampleRate(1.0)),
  )
  let context = DspContext(sample_rate=SampleRate(1000.0), block_size=0)
  let buffer = AudioBuffer::filled(4, init=1.0)

  env.gate_on()
  ignore(env.tick())
  let level_before = env.level()

  env.process(context, buffer)

  assert_true(env.stage() is EnvStage::Attack)
  assert_eq(env.level(), level_before)
  assert_eq(buffer.get(0), 1.0)
  assert_eq(buffer.get(1), 1.0)
  assert_eq(buffer.get(2), 1.0)
  assert_eq(buffer.get(3), 1.0)
}

///|
test "delay line process respects context block size" {
  let delay = DelayLine(DelaySamples(1, capacity=4))
  let context = DspContext(sample_rate=SampleRate(48000.0), block_size=2)
  let buffer = AudioBuffer(make_delay_process_samples())

  delay.process(context, buffer)

  assert_eq(buffer.get(0), 0.0)
  assert_eq(buffer.get(1), 1.0)
  assert_eq(buffer.get(2), 0.0)
  assert_eq(buffer.get(3), 0.0)
}

///|
test "delay line zero-sample process writes silence" {
  let delay = DelayLine(DelaySamples(1, capacity=4))
  let context = DspContext(sample_rate=SampleRate(48000.0), block_size=0)
  let buffer = AudioBuffer(make_delay_process_samples())

  delay.process(context, buffer)

  assert_true(buffer.every(sample => sample == 0.0))
}

///|
fn make_delay_process_samples() -> FixedArray[Float] {
  let samples : FixedArray[Float] = FixedArray::make(4, 0.0)
  samples[0] = 1.0
  samples[1] = 2.0
  samples[2] = 3.0
  samples[3] = 4.0
  samples
}
