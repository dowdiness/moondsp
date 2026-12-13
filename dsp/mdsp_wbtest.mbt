///|
test "reset rewinds phase to zero" {
  let osc = Oscillator()

  ignore(osc.tick_sine(step=PhaseStep::from_hz(440.0, SampleRate(48000.0))))
  ignore(osc.tick_sine(step=PhaseStep::from_hz(440.0, SampleRate(48000.0))))
  assert_true(osc.phase() > 0.0)

  osc.reset()

  assert_eq(osc.phase(), 0.0)
  assert_eq(
    osc.tick_sine(step=PhaseStep::from_hz(440.0, SampleRate(48000.0))),
    0.0,
  )
}

///|
test "process_waveform respects slice length and leaves tail untouched" {
  let osc = Oscillator()
  let rate = SampleRate(48000.0)
  let buffer = AudioBuffer::filled(4, init=1.0)

  osc.fill_waveform(
    buffer.mut_view(end=2),
    waveform=Waveform::Saw,
    step=PhaseStep::from_hz(440.0, rate),
  )

  assert_true(buffer.get(0) != 1.0)
  assert_true(buffer.get(1) != 1.0)
  assert_eq(buffer.get(2), 1.0)
  assert_eq(buffer.get(3), 1.0)
}

///|
test "waveform selection preserves shared phase progression" {
  let osc = Oscillator()

  ignore(
    osc.tick_waveform(
      waveform=Waveform::Saw,
      step=PhaseStep::from_hz(440.0, SampleRate(48000.0)),
    ),
  )
  let phase_after_saw = osc.phase()
  ignore(
    osc.tick_waveform(
      waveform=Waveform::Triangle,
      step=PhaseStep::from_hz(440.0, SampleRate(48000.0)),
    ),
  )

  // 440 / 48000 · 2³² = 39370533.55 units, truncated, twice.
  assert_eq(phase_after_saw, 39370533.0 * 0x1.0p-32)
  assert_eq(osc.phase(), 2.0 * 39370533.0 * 0x1.0p-32)
}

///|
test "fill_waveform(Sine) respects slice length and leaves tail untouched" {
  let osc = Oscillator()
  let rate = SampleRate(48000.0)
  let buffer = AudioBuffer::filled(4, init=1.0)

  osc.fill_waveform(
    buffer.mut_view(end=2),
    waveform=Waveform::Sine,
    step=PhaseStep::from_hz(440.0, rate),
  )

  assert_eq(buffer.get(0), 0.0)
  assert_true(buffer.get(1) != 0.0)
  assert_eq(buffer.get(2), 1.0)
  assert_eq(buffer.get(3), 1.0)
}

///|
test "mix respects input slice length" {
  let output = AudioBuffer::copy_of(make_mix_output_samples_wb())
  let input = AudioBuffer::copy_of(make_mix_input_samples_wb())

  output.mix_from(input.view(end=2))

  assert_eq(output.get(0), 0.35)
  assert_eq(output.get(1), -0.3)
  assert_eq(output.get(2), 0.0)
  assert_eq(output.get(3), 0.0)
}

///|
test "mix stops at the shorter input length" {
  let output = AudioBuffer::copy_of(make_mix_output_samples_wb())
  let input = AudioBuffer::copy_of(make_short_mix_input_samples_wb())

  output.mix_from(input.view())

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
test "noise respects slice length and leaves tail untouched" {
  let noise = Noise(17U)
  let buffer = AudioBuffer::filled(4, init=1.0)

  noise.fill(buffer.mut_view(end=2))

  assert_true(buffer.get(0) != 0.0)
  assert_true(buffer.get(1) != 0.0)
  assert_eq(buffer.get(2), 1.0)
  assert_eq(buffer.get(3), 1.0)
}

///|
test "adsr zero times transition immediately" {
  let env = Adsr(
    attack=StageTime::seconds(0.0, SampleRate(1.0)),
    decay=StageTime::seconds(0.0, SampleRate(1.0)),
    sustain=SustainLevel(0.25),
    release=StageTime::seconds(0.0, SampleRate(1.0)),
  )
  env.gate_on()
  assert_eq(env.tick(), 0.25)
  assert_true(env.stage() is EnvStage::Sustain)

  env.gate_off()
  assert_eq(env.tick(), 0.0)
  assert_true(env.stage() is EnvStage::Idle)
}

///|
test "adsr process respects slice length" {
  let env = Adsr(
    attack=StageTime::seconds(0.0, SampleRate(1.0)),
    decay=StageTime::seconds(0.0, SampleRate(1.0)),
    sustain=SustainLevel(0.5),
    release=StageTime::seconds(10.0, SampleRate(1.0)),
  )
  let buffer = AudioBuffer::filled(4, init=1.0)

  env.gate_on()
  env.fill(buffer.mut_view(end=2))

  assert_eq(buffer.get(0), 0.5)
  assert_eq(buffer.get(1), 0.5)
  assert_eq(buffer.get(2), 1.0)
  assert_eq(buffer.get(3), 1.0)
}

///|
test "adsr zero-sample process preserves state" {
  let env = Adsr(
    attack=StageTime::seconds(10.0, SampleRate(1.0)),
    decay=StageTime::seconds(10.0, SampleRate(1.0)),
    sustain=SustainLevel(0.5),
    release=StageTime::seconds(10.0, SampleRate(1.0)),
  )
  let buffer = AudioBuffer::filled(4, init=1.0)

  env.gate_on()
  ignore(env.tick())
  let level_before = env.level()

  env.fill(buffer.mut_view(end=0))

  assert_true(env.stage() is EnvStage::Attack)
  assert_eq(env.level(), level_before)
  assert_eq(buffer.get(0), 1.0)
  assert_eq(buffer.get(1), 1.0)
  assert_eq(buffer.get(2), 1.0)
  assert_eq(buffer.get(3), 1.0)
}

///|
test "delay line process respects slice length" {
  let delay = DelayLine(DelaySamples(samples=1, capacity=4))
  let buffer = AudioBuffer::copy_of(make_delay_process_samples())

  delay.process_in_place(buffer.mut_view(end=2))

  assert_eq(buffer.get(0), 0.0)
  assert_eq(buffer.get(1), 1.0)
  assert_eq(buffer.get(2), 3.0)
  assert_eq(buffer.get(3), 4.0)
}

///|
test "delay line zero-sample process leaves buffer unchanged" {
  let delay = DelayLine(DelaySamples(samples=1, capacity=4))
  let buffer = AudioBuffer::copy_of(make_delay_process_samples())

  delay.process_in_place(buffer.mut_view(end=0))

  assert_eq(buffer.get(0), 1.0)
  assert_eq(buffer.get(1), 2.0)
  assert_eq(buffer.get(2), 3.0)
  assert_eq(buffer.get(3), 4.0)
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
