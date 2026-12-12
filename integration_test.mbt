///|
const GRAPH_VOICE_SAMPLE_RATE : Double = 1000.0

///|
const GRAPH_VOICE_BLOCK_SIZE : Int32 = 8

///|
const GRAPH_VOICE_FREQ : Double = 125.0

///|
const GRAPH_VOICE_CUTOFF : Double = 120.0

///|
const GRAPH_VOICE_Q : Double = 0.707

///|
const GRAPH_VOICE_GAIN : Double = 0.8

///|
const GRAPH_VOICE_CLIP : Double = 0.35

///|
const GRAPH_VOICE_SUSTAIN : Double = 0.5

///|
const GRAPH_VOICE_RELEASE : Double = 0.002

///|
const GRAPH_VOICE_MAX_DELAY : Double = 0.004

///|
const GRAPH_VOICE_DELAY : Double = 0.002

///|
const GRAPH_VOICE_DELAY_SAMPLES : Int32 = 2

///|
const GRAPH_VOICE_RELEASE_TAIL_LIMIT : Double = 0.001

///|
const GRAPH_FEEDBACK_SAMPLE_RATE : Double = 1000.0

///|
const GRAPH_FEEDBACK_BLOCK_SIZE : Int32 = 8

///|
const GRAPH_FEEDBACK_GAIN : Double = 0.5

///|
const GRAPH_FEEDBACK_RETUNED_GAIN : Double = 0.25

///|
const GRAPH_FEEDBACK_RETUNED_CONSTANT : Double = 2.0

///|
const GRAPH_MULTI_SOURCE_SAMPLE_RATE : Double = 48000.0

///|
const GRAPH_MULTI_SOURCE_BLOCK_SIZE : Int32 = 16

///|
const GRAPH_MULTI_SOURCE_OSC_FREQ : Double = 220.0

///|
const GRAPH_MULTI_SOURCE_NOISE_SEED : UInt32 = 456U

///|
const GRAPH_MULTI_SOURCE_NOISE_GAIN : Double = 0.2

///|
const GRAPH_MULTI_SOURCE_CUTOFF : Double = 500.0

///|
const GRAPH_MULTI_SOURCE_RETUNED_CUTOFF : Double = 4000.0

///|
const GRAPH_MULTI_SOURCE_Q : Double = 0.707

///|
const GRAPH_MULTI_SOURCE_OUTPUT_GAIN : Double = 0.6

///|
const GRAPH_MULTI_SOURCE_CLIP : Double = 0.5

///|
const GRAPH_STEREO_SAMPLE_RATE : Double = 48000.0

///|
const GRAPH_STEREO_BLOCK_SIZE : Int32 = 16

///|
const GRAPH_STEREO_FREQ : Double = 330.0

///|
const GRAPH_STEREO_GAIN : Double = 0.6

///|
const GRAPH_STEREO_BATCH_GAIN : Double = 0.3

///|
const GRAPH_STEREO_POST_GAIN : Double = 0.8

///|
const GRAPH_STEREO_CLIP : Double = 0.2

///|
const GRAPH_STEREO_CENTER : Double = 0.0

///|
const GRAPH_STEREO_HARD_LEFT : Double = -1.0

///|
const GRAPH_STEREO_HARD_RIGHT : Double = 1.0

///|
const GRAPH_STEREO_FILTER_INITIAL_CUTOFF : Double = 180.0

///|
const GRAPH_STEREO_FILTER_RETUNED_CUTOFF : Double = 4000.0

///|
const GRAPH_STEREO_FILTER_Q : Double = 0.707

///|
let graph_stereo_max_delay : Double = 8.0 / GRAPH_STEREO_SAMPLE_RATE

///|
let graph_stereo_delay : Double = 4.0 / GRAPH_STEREO_SAMPLE_RATE

///|
const GRAPH_STEREO_DELAY_FEEDBACK : Double = 0.5

///|
const GRAPH_STEREO_CENTER_GAIN : Double = 0.7071067811865476

///|
const INTEGRATION_BUFFER_EPSILON : Double = 0.000000000001

///|
const GRAPH_HIGHPASS_SAMPLE_RATE : Double = 48000.0

///|
const GRAPH_HIGHPASS_BLOCK_SIZE : Int32 = 32

///|
const GRAPH_HIGHPASS_FREQ : Double = 220.0

///|
const GRAPH_HIGHPASS_INITIAL_CUTOFF : Double = 2000.0

///|
const GRAPH_HIGHPASS_RETUNED_CUTOFF : Double = 100.0

///|
const GRAPH_HIGHPASS_Q : Double = 0.707

///|
const GRAPH_HIGHPASS_CLIP : Double = 0.9

///|
const GRAPH_BANDPASS_SAMPLE_RATE : Double = 48000.0

///|
const GRAPH_BANDPASS_BLOCK_SIZE : Int32 = 32

///|
const GRAPH_BANDPASS_FREQ : Double = 440.0

///|
const GRAPH_BANDPASS_INITIAL_CUTOFF : Double = 2000.0

///|
const GRAPH_BANDPASS_RETUNED_CUTOFF : Double = 440.0

///|
const GRAPH_BANDPASS_Q : Double = 1.2

///|
const GRAPH_BANDPASS_CLIP : Double = 0.9

///|
test "voice chain stays bounded across note on and release" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
  let osc = @moondsp.Oscillator()
  let env = @moondsp.Adsr(
    attack=@moondsp.StageTime(0.0, context.sample_rate()),
    decay=@moondsp.StageTime(0.0, context.sample_rate()),
    sustain=@moondsp.SustainLevel(0.5),
    release=@moondsp.StageTime(0.005, context.sample_rate()),
  )
  let filter = @moondsp.Biquad()
  let delay = @moondsp.DelayLine(@moondsp.DelaySamples(2, capacity=4))
  let signal = @moondsp.AudioBuffer::filled(16)
  let envelope = @moondsp.AudioBuffer::filled(16)

  filter.configure(
    @moondsp.BiquadMode::LowPass,
    @moondsp.CutoffFrequency(1200.0, context.sample_rate()),
    @moondsp.QFactor(0.707),
  )

  env.gate_on()
  osc.process_waveform(
    output=signal.mut_view(),
    waveform=@moondsp.Waveform::Saw,
    step=@moondsp.PhaseStep(220.0, context.sample_rate()),
  )
  env.process(envelope.mut_view())
  integration_apply_modulation(signal, envelope)
  filter.process(signal.mut_view())
  integration_scale(signal, 0.8)

  assert_true(integration_buffer_is_finite_and_bounded(signal, 1.0))
  assert_true(integration_any_non_zero(signal))

  delay.process(signal.mut_view())

  assert_true(integration_buffer_is_finite_and_bounded(signal, 1.0))
  assert_true(integration_any_non_zero(signal))
  assert_true(env.stage() is @moondsp.EnvStage::Sustain)

  env.gate_off()
  osc.process_waveform(
    output=signal.mut_view(),
    waveform=@moondsp.Waveform::Saw,
    step=@moondsp.PhaseStep(220.0, context.sample_rate()),
  )
  env.process(envelope.mut_view())
  integration_apply_modulation(signal, envelope)
  filter.process(signal.mut_view())
  integration_scale(signal, 0.8)

  assert_true(integration_buffer_is_finite_and_bounded(signal, 1.0))
  assert_true(integration_any_non_zero(signal))

  delay.process(signal.mut_view())

  assert_true(integration_buffer_is_finite_and_bounded(signal, 1.0))
  assert_true(env.stage() is @moondsp.EnvStage::Release)
}

///|
test "mixed oscillator and noise buses remain finite and bounded" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
  let osc = @moondsp.Oscillator()
  let noise = @moondsp.Noise(123U)
  let smoother = @moondsp.ParamSmoother(
    IntegrationGain(0.0),
    smoothing=@moondsp.SmoothingTime(0.001, context.sample_rate()),
  )
  let filter = @moondsp.Biquad()
  let tone = @moondsp.AudioBuffer::filled(16)
  let noise_bus = @moondsp.AudioBuffer::filled(16)

  filter.configure(
    @moondsp.BiquadMode::HighPass,
    @moondsp.CutoffFrequency(800.0, context.sample_rate()),
    @moondsp.QFactor(0.707),
  )

  osc.process_waveform(
    output=tone.mut_view(),
    waveform=@moondsp.Waveform::Triangle,
    step=@moondsp.PhaseStep(110.0, context.sample_rate()),
  )
  let tone_before_mix = integration_copy_samples(tone)
  noise.process(noise_bus.mut_view())
  filter.process(noise_bus.mut_view())

  smoother.set_target(IntegrationGain(0.5))
  integration_apply_smoothed_gain(noise_bus, smoother)

  assert_true(integration_buffer_is_finite_and_bounded(noise_bus, 1.0))
  assert_true(integration_any_non_zero(noise_bus))

  tone.mix_from(noise_bus.as_view())
  assert_true(integration_buffer_is_finite_and_bounded(tone, 2.0))
  assert_true(
    integration_buffer_differs_from_fixed_array(tone, tone_before_mix),
  )
  assert_true(integration_any_non_zero(tone))
  assert_true(smoother.current().0 > 0.0)
  assert_true(smoother.current().0 < 0.5)
}

///|
test "stereo voice path with pan stays balanced and bounded" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
  let osc = @moondsp.Oscillator()
  let env = @moondsp.Adsr(
    attack=@moondsp.StageTime(0.0, context.sample_rate()),
    decay=@moondsp.StageTime(0.0, context.sample_rate()),
    sustain=@moondsp.SustainLevel(0.6),
    release=@moondsp.StageTime(0.01, context.sample_rate()),
  )
  let filter = @moondsp.Biquad()
  let centre = @moondsp.PanPosition(0.0)
  let mono = @moondsp.AudioBuffer::filled(16)
  let envelope = @moondsp.AudioBuffer::filled(16)
  let left = @moondsp.AudioBuffer::filled(16)
  let right = @moondsp.AudioBuffer::filled(16)

  filter.configure(
    @moondsp.BiquadMode::BandPass,
    @moondsp.CutoffFrequency(900.0, context.sample_rate()),
    @moondsp.QFactor(0.9),
  )

  env.gate_on()
  osc.process_waveform(
    output=mono.mut_view(),
    waveform=@moondsp.Waveform::Triangle,
    step=@moondsp.PhaseStep(330.0, context.sample_rate()),
  )
  env.process(envelope.mut_view())
  integration_apply_modulation(mono, envelope)
  filter.process(mono.mut_view())
  integration_scale(mono, 0.8)

  assert_true(integration_buffer_is_finite_and_bounded(mono, 1.0))
  assert_true(integration_any_non_zero(mono))

  let left_gain = @moondsp.pan_left_gain(centre)
  let right_gain = @moondsp.pan_right_gain(centre)
  for index in 0..<mono.length() {
    left.set(index, mono.get(index) * left_gain)
    right.set(index, mono.get(index) * right_gain)
  }

  assert_true(integration_buffer_is_finite_and_bounded(left, 1.0))
  assert_true(integration_buffer_is_finite_and_bounded(right, 1.0))
  assert_true(integration_any_non_zero(left))
  assert_true(integration_any_non_zero(right))
  assert_true(integration_buffers_close(left, right, 0.000000001))
}

///|
test "compiled stereo graph voice path responds to runtime pan updates" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_STEREO_SAMPLE_RATE),
    block_size=GRAPH_STEREO_BLOCK_SIZE,
  )
  let patch : @moondsp.Patch[TestKey] = @moondsp.Patch::build_stereo(p => {
    p
    .oscillator(p.constant(GRAPH_STEREO_FREQ), waveform=Triangle)
    .gain(GRAPH_STEREO_GAIN)
    .pan(
      GRAPH_STEREO_CENTER,
      bind=@moondsp.ParamBind(Param("pan", @moondsp.NodeParam::Position)),
    )
    .gain(GRAPH_STEREO_POST_GAIN)
    .clip(GRAPH_STEREO_CLIP)
  })
  let compiled = @moondsp.PatchRuntime(patch, context)
  let left_output = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)
  let right_output = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)

  compiled.process()

  keep_block(compiled.output().left(), left_output)

  keep_block(compiled.output().right(), right_output)

  assert_true(
    integration_buffer_is_finite_and_bounded(left_output, GRAPH_STEREO_CLIP),
  )
  assert_true(
    integration_buffer_is_finite_and_bounded(right_output, GRAPH_STEREO_CLIP),
  )
  assert_true(integration_any_non_zero(left_output))
  assert_true(integration_any_non_zero(right_output))
  assert_true(
    integration_buffers_close(
      left_output,
      right_output,
      INTEGRATION_BUFFER_EPSILON,
    ),
  )

  assert_true(
    compiled.apply(
      staged(key => compiled.control(key), key => compiled.gate_control(key), [
        (Param("pan", Position), GRAPH_STEREO_HARD_LEFT),
      ]),
    )
    is Applied,
  )
  compiled.process()
  keep_block(compiled.output().left(), left_output)
  keep_block(compiled.output().right(), right_output)

  assert_true(
    integration_buffer_is_finite_and_bounded(left_output, GRAPH_STEREO_CLIP),
  )
  assert_true(
    integration_buffer_is_finite_and_bounded(right_output, GRAPH_STEREO_CLIP),
  )
  assert_true(integration_any_non_zero(left_output))
  assert_true(right_output.all(sample => sample == 0.0))
  assert_true(
    integration_abs_sum(left_output) > integration_abs_sum(right_output),
  )
}

///|
test "compiled stereo graph applies batched control frames" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_STEREO_SAMPLE_RATE),
    block_size=GRAPH_STEREO_BLOCK_SIZE,
  )
  let patch : @moondsp.Patch[TestKey] = @moondsp.Patch::build_stereo(p => {
    p
    .oscillator(p.constant(GRAPH_STEREO_FREQ), waveform=Triangle)
    .gain(
      GRAPH_STEREO_GAIN,
      bind=@moondsp.ParamBind(Param("gain", @moondsp.NodeParam::Gain)),
    )
    .pan(
      GRAPH_STEREO_CENTER,
      bind=@moondsp.ParamBind(Param("pan", @moondsp.NodeParam::Position)),
    )
    .gain(
      GRAPH_STEREO_POST_GAIN,
      bind=@moondsp.ParamBind(Param("post", @moondsp.NodeParam::Gain)),
    )
    .clip(
      GRAPH_STEREO_CLIP,
      bind=@moondsp.ParamBind(Param("clip", @moondsp.NodeParam::Threshold)),
    )
  })
  let compiled = @moondsp.PatchRuntime(patch, context)
  let left_output = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)
  let right_output = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)

  assert_true(
    compiled.apply(
      staged(key => compiled.control(key), key => compiled.gate_control(key), [
        (Param("gain", Gain), GRAPH_STEREO_BATCH_GAIN),
        (Param("pan", Position), GRAPH_STEREO_HARD_LEFT),
        (Param("post", Gain), HALF_GAIN),
      ]),
    )
    is Applied,
  )
  compiled.process()
  keep_block(compiled.output().left(), left_output)
  keep_block(compiled.output().right(), right_output)

  assert_true(integration_buffer_is_finite_and_bounded(left_output, HALF_GAIN))
  assert_true(integration_buffer_is_finite_and_bounded(right_output, HALF_GAIN))
  assert_true(integration_any_non_zero(left_output))
  assert_true(right_output.all(sample => sample == 0.0))
  assert_true(
    integration_abs_sum(left_output) > integration_abs_sum(right_output),
  )

  assert_true(
    compiled.apply(
      staged(key => compiled.control(key), key => compiled.gate_control(key), [
        (Param("pan", Position), GRAPH_STEREO_CENTER),
        (Param("pan", Position), GRAPH_STEREO_HARD_RIGHT),
        (Param("clip", Threshold), GRAPH_STEREO_CLIP),
      ]),
    )
    is Applied,
  )
  compiled.process()
  keep_block(compiled.output().left(), left_output)
  keep_block(compiled.output().right(), right_output)

  assert_true(
    integration_buffer_is_finite_and_bounded(left_output, GRAPH_STEREO_CLIP),
  )
  assert_true(
    integration_buffer_is_finite_and_bounded(right_output, GRAPH_STEREO_CLIP),
  )
  assert_true(left_output.all(sample => sample == 0.0))
  assert_true(integration_any_non_zero(right_output))
  assert_true(
    integration_abs_sum(right_output) > integration_abs_sum(left_output),
  )
}

///|
test "compiled stereo graph stereo biquad retune changes output" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_STEREO_SAMPLE_RATE),
    block_size=GRAPH_STEREO_BLOCK_SIZE,
  )
  let patch : @moondsp.Patch[TestKey] = @moondsp.Patch::build_stereo(p => {
    p
    .oscillator(p.constant(GRAPH_STEREO_FREQ), waveform=Triangle)
    .pan(GRAPH_STEREO_CENTER)
    .biquad(
      mode=LowPass,
      cutoff_hz=GRAPH_STEREO_FILTER_INITIAL_CUTOFF,
      q=GRAPH_STEREO_FILTER_Q,
      cutoff_bind=@moondsp.ParamBind(
        Param("filter", @moondsp.NodeParam::Cutoff),
      ),
    )
    .gain(GRAPH_STEREO_POST_GAIN)
    .clip(GRAPH_STEREO_CLIP)
  })
  let baseline = @moondsp.PatchRuntime(patch, context)
  let retuned = @moondsp.PatchRuntime(patch, context)
  let baseline_left = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)
  let baseline_right = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)
  let retuned_left = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)
  let retuned_right = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)

  baseline.process()

  keep_block(baseline.output().left(), baseline_left)

  keep_block(baseline.output().right(), baseline_right)
  retuned.process()
  keep_block(retuned.output().left(), retuned_left)
  keep_block(retuned.output().right(), retuned_right)

  assert_true(integration_any_non_zero(baseline_left))
  assert_true(integration_any_non_zero(retuned_left))
  assert_true(
    integration_buffers_close(
      baseline_left,
      baseline_right,
      INTEGRATION_BUFFER_EPSILON,
    ),
  )
  assert_true(
    integration_buffers_close(
      retuned_left,
      retuned_right,
      INTEGRATION_BUFFER_EPSILON,
    ),
  )

  assert_true(
    retuned.apply(
      staged(key => retuned.control(key), key => retuned.gate_control(key), [
        (Param("filter", Cutoff), GRAPH_STEREO_FILTER_RETUNED_CUTOFF),
      ]),
    )
    is Applied,
  )
  retuned.process()
  keep_block(retuned.output().left(), retuned_left)
  keep_block(retuned.output().right(), retuned_right)

  assert_true(
    integration_buffer_is_finite_and_bounded(baseline_left, GRAPH_STEREO_CLIP),
  )
  assert_true(
    integration_buffer_is_finite_and_bounded(retuned_left, GRAPH_STEREO_CLIP),
  )
  assert_false(
    integration_buffers_close(
      baseline_left,
      retuned_left,
      INTEGRATION_BUFFER_EPSILON,
    ),
  )
  assert_true(
    integration_abs_sum(retuned_left) > integration_abs_sum(baseline_left),
  )
}

///|
test "compiled stereo graph stereo delay retune changes output" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_STEREO_SAMPLE_RATE),
    block_size=GRAPH_STEREO_BLOCK_SIZE,
  )
  let patch : @moondsp.Patch[TestKey] = @moondsp.Patch::build_stereo(p => {
    p
    .constant(1.0)
    .pan(GRAPH_STEREO_CENTER)
    .delay(
      max_delay=graph_stereo_max_delay,
      delay=graph_stereo_delay,
      delay_bind=@moondsp.ParamBind(
        Param("delay", @moondsp.NodeParam::DelayTime),
      ),
    )
  })
  let baseline = @moondsp.PatchRuntime(patch, context)
  let retuned = @moondsp.PatchRuntime(patch, context)
  let baseline_left = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)
  let baseline_right = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)
  let retuned_left = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)
  let retuned_right = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)

  baseline.process()

  keep_block(baseline.output().left(), baseline_left)

  keep_block(baseline.output().right(), baseline_right)
  assert_true(
    retuned.apply(
      staged(key => retuned.control(key), key => retuned.gate_control(key), [
        (Param("delay", DelayTime), 0.0),
      ]),
    )
    is Applied,
  )
  retuned.process()
  keep_block(retuned.output().left(), retuned_left)
  keep_block(retuned.output().right(), retuned_right)

  assert_true(
    integration_buffer_is_finite_and_bounded(
      baseline_left,
      GRAPH_STEREO_CENTER_GAIN,
    ),
  )
  assert_true(
    integration_buffer_is_finite_and_bounded(
      retuned_left,
      GRAPH_STEREO_CENTER_GAIN,
    ),
  )
  assert_true(
    integration_buffers_close(
      baseline_left,
      baseline_right,
      INTEGRATION_BUFFER_EPSILON,
    ),
  )
  assert_true(
    integration_buffers_close(
      retuned_left,
      retuned_right,
      INTEGRATION_BUFFER_EPSILON,
    ),
  )
  assert_false(
    integration_buffers_close(
      baseline_left,
      retuned_left,
      INTEGRATION_BUFFER_EPSILON,
    ),
  )
  assert_true(
    integration_abs_sum(retuned_left) > integration_abs_sum(baseline_left),
  )
}

///|
test "compiled stereo graph stereo delay feedback increases tail energy" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_STEREO_SAMPLE_RATE),
    block_size=GRAPH_STEREO_BLOCK_SIZE,
  )
  let patch : @moondsp.Patch[TestKey] = @moondsp.Patch::build_stereo(p => {
    p
    .constant(1.0)
    .pan(GRAPH_STEREO_CENTER)
    .delay(
      max_delay=graph_stereo_max_delay,
      delay=graph_stereo_delay,
      feedback_bind=@moondsp.ParamBind(
        Param("delay", @moondsp.NodeParam::Feedback),
      ),
    )
  })
  let baseline = @moondsp.PatchRuntime(patch, context)
  let retuned = @moondsp.PatchRuntime(patch, context)
  let baseline_left = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)
  let baseline_right = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)
  let retuned_left = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)
  let retuned_right = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)

  baseline.process()

  keep_block(baseline.output().left(), baseline_left)

  keep_block(baseline.output().right(), baseline_right)
  retuned.process()
  keep_block(retuned.output().left(), retuned_left)
  keep_block(retuned.output().right(), retuned_right)
  assert_true(
    retuned.apply(
      staged(key => retuned.control(key), key => retuned.gate_control(key), [
        (Param("delay", Feedback), GRAPH_STEREO_DELAY_FEEDBACK),
      ]),
    )
    is Applied,
  )
  baseline.process()
  keep_block(baseline.output().left(), baseline_left)
  keep_block(baseline.output().right(), baseline_right)
  retuned.process()
  keep_block(retuned.output().left(), retuned_left)
  keep_block(retuned.output().right(), retuned_right)

  assert_true(
    integration_buffer_is_finite_and_bounded(
      baseline_left,
      GRAPH_STEREO_CENTER_GAIN,
    ),
  )
  assert_true(integration_buffer_is_finite_and_bounded(retuned_left, 2.0))
  assert_true(
    integration_buffers_close(
      baseline_left,
      baseline_right,
      INTEGRATION_BUFFER_EPSILON,
    ),
  )
  assert_true(
    integration_buffers_close(
      retuned_left,
      retuned_right,
      INTEGRATION_BUFFER_EPSILON,
    ),
  )
  assert_true(
    integration_abs_sum(retuned_left) > integration_abs_sum(baseline_left),
  )
}

///|
test "compiled graph stereo delay mixdown matches equivalent mono delay path" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_STEREO_SAMPLE_RATE),
    block_size=GRAPH_STEREO_BLOCK_SIZE,
  )
  let stereo_patch : @moondsp.Patch[Unit] = @moondsp.Patch::build(p => {
    p
    .constant(1.0)
    .pan(GRAPH_STEREO_CENTER)
    .delay(max_delay=graph_stereo_max_delay, delay=graph_stereo_delay)
    .mixdown()
  })
  let mono_patch : @moondsp.Patch[Unit] = @moondsp.Patch::build(p => {
    p
    .constant(GRAPH_STEREO_CENTER_GAIN)
    .delay(max_delay=graph_stereo_max_delay, delay=graph_stereo_delay)
  })
  let stereo_mixdown = @moondsp.PatchRuntime(stereo_patch, context)
  let mono = @moondsp.PatchRuntime(mono_patch, context)
  let stereo_mixdown_output = @moondsp.AudioBuffer::filled(
    GRAPH_STEREO_BLOCK_SIZE,
  )
  let mono_output = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)

  stereo_mixdown.process()

  keep_block(stereo_mixdown.output().left(), stereo_mixdown_output)
  mono.process()
  keep_block(mono.output().left(), mono_output)

  assert_true(
    integration_buffer_is_finite_and_bounded(
      stereo_mixdown_output,
      GRAPH_STEREO_CENTER_GAIN,
    ),
  )
  assert_true(
    integration_buffers_close(
      stereo_mixdown_output,
      mono_output,
      INTEGRATION_BUFFER_EPSILON,
    ),
  )
}

///|
test "compiled graph stereo mixdown matches equivalent mono gain path" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_STEREO_SAMPLE_RATE),
    block_size=GRAPH_STEREO_BLOCK_SIZE,
  )
  let mono_gain = GRAPH_STEREO_GAIN *
    GRAPH_STEREO_POST_GAIN *
    0.7071067811865476
  let stereo_patch : @moondsp.Patch[Unit] = @moondsp.Patch::build(p => {
    p
    .oscillator(p.constant(GRAPH_STEREO_FREQ), waveform=Triangle)
    .gain(GRAPH_STEREO_GAIN)
    .pan(GRAPH_STEREO_CENTER)
    .gain(GRAPH_STEREO_POST_GAIN)
    .clip(1.0)
    .mixdown()
  })
  let mono_patch : @moondsp.Patch[Unit] = @moondsp.Patch::build(p => {
    p
    .oscillator(p.constant(GRAPH_STEREO_FREQ), waveform=Triangle)
    .gain(mono_gain)
    .clip(1.0)
  })
  let stereo_mixdown = @moondsp.PatchRuntime(stereo_patch, context)
  let mono = @moondsp.PatchRuntime(mono_patch, context)
  let stereo_mixdown_output = @moondsp.AudioBuffer::filled(
    GRAPH_STEREO_BLOCK_SIZE,
  )
  let mono_output = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)

  stereo_mixdown.process()

  keep_block(stereo_mixdown.output().left(), stereo_mixdown_output)
  mono.process()
  keep_block(mono.output().left(), mono_output)

  assert_true(
    integration_buffer_is_finite_and_bounded(stereo_mixdown_output, 1.0),
  )
  assert_true(integration_any_non_zero(stereo_mixdown_output))
  // The stereo chain rounds three gains separately; mono applies one gain.
  assert_true(
    integration_buffers_close(stereo_mixdown_output, mono_output, 1.2e-7),
  )
}

///|
test "compiled graph z^-1 feedback cycle persists across blocks and stays bounded" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_FEEDBACK_SAMPLE_RATE),
    block_size=GRAPH_FEEDBACK_BLOCK_SIZE,
  )
  let patch : @moondsp.Patch[Unit] = @moondsp.Patch::build(p => {
    let constant = p.constant(1.0)
    p.feedback(fb => (constant + fb).gain(GRAPH_FEEDBACK_GAIN))
  })
  let compiled = @moondsp.PatchRuntime(patch, context)
  let first_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)

  compiled.process()

  keep_block(compiled.output().left(), first_block)
  compiled.process()
  keep_block(compiled.output().left(), second_block)

  assert_true(integration_buffer_is_finite_and_bounded(first_block, 1.0))
  assert_true(integration_buffer_is_finite_and_bounded(second_block, 1.0))
  assert_true(
    (first_block.get(0) - Float::from_double(GRAPH_FEEDBACK_GAIN)).abs() <
    Float::from_double(INTEGRATION_BUFFER_EPSILON),
  )
  assert_true(
    (first_block.get(1) - 0.75).abs() <
    Float::from_double(INTEGRATION_BUFFER_EPSILON),
  )
  assert_true(
    (second_block.get(0) - 0.998046875).abs() <
    Float::from_double(INTEGRATION_BUFFER_EPSILON),
  )
  assert_true(second_block.get(0) > first_block.get(first_block.length() - 1))
}

///|
test "compiled graph z^-1 feedback cycle applies batched runtime changes" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_FEEDBACK_SAMPLE_RATE),
    block_size=GRAPH_FEEDBACK_BLOCK_SIZE,
  )
  let patch : @moondsp.Patch[TestKey] = @moondsp.Patch::build(p => {
    let constant = p.param(Param("constant", Value), default=1.0)
    p.feedback(fb => {
      (constant + fb).gain(
        GRAPH_FEEDBACK_GAIN,
        bind=@moondsp.ParamBind(Param("feedback", @moondsp.NodeParam::Gain)),
      )
    })
  })
  let compiled = @moondsp.PatchRuntime(patch, context)
  let first_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)

  compiled.process()

  keep_block(compiled.output().left(), first_block)
  assert_true(
    compiled.apply(
      staged(key => compiled.control(key), key => compiled.gate_control(key), [
        (Param("constant", Value), GRAPH_FEEDBACK_RETUNED_CONSTANT),
        (Param("feedback", Gain), GRAPH_FEEDBACK_RETUNED_GAIN),
      ]),
    )
    is Applied,
  )
  compiled.process()
  keep_block(compiled.output().left(), second_block)

  assert_true(integration_buffer_is_finite_and_bounded(second_block, 0.75))
  assert_true(
    (second_block.get(0) - 0.7490234375).abs() <
    Float::from_double(INTEGRATION_BUFFER_EPSILON),
  )
  assert_true(
    (second_block.get(1) - 0.687255859375).abs() <
    Float::from_double(INTEGRATION_BUFFER_EPSILON),
  )
  assert_true(second_block.get(second_block.length() - 1) < second_block.get(0))
}

///|
test "compiled stereo graph mono z^-1 feedback cycle persists across blocks" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_FEEDBACK_SAMPLE_RATE),
    block_size=GRAPH_FEEDBACK_BLOCK_SIZE,
  )
  let patch : @moondsp.Patch[Unit] = @moondsp.Patch::build_stereo(p => {
    let constant = p.constant(1.0)
    p
    .feedback(fb => (constant + fb).gain(GRAPH_FEEDBACK_GAIN))
    .pan(GRAPH_STEREO_CENTER)
  })
  let compiled = @moondsp.PatchRuntime(patch, context)
  let first_left = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let first_right = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_left = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_right = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)

  compiled.process()

  keep_block(compiled.output().left(), first_left)

  keep_block(compiled.output().right(), first_right)
  compiled.process()
  keep_block(compiled.output().left(), second_left)
  keep_block(compiled.output().right(), second_right)

  assert_true(
    integration_buffer_is_finite_and_bounded(
      first_left,
      GRAPH_STEREO_CENTER_GAIN,
    ),
  )
  assert_true(
    integration_buffer_is_finite_and_bounded(
      second_left,
      GRAPH_STEREO_CENTER_GAIN,
    ),
  )
  assert_true(
    integration_buffers_close(
      first_left,
      first_right,
      INTEGRATION_BUFFER_EPSILON,
    ),
  )
  assert_true(
    integration_buffers_close(
      second_left,
      second_right,
      INTEGRATION_BUFFER_EPSILON,
    ),
  )
  assert_true(
    (first_left.get(0) -
    Float::from_double(GRAPH_FEEDBACK_GAIN) *
    Float::from_double(GRAPH_STEREO_CENTER_GAIN)).abs() <
    Float::from_double(INTEGRATION_BUFFER_EPSILON),
  )
  assert_true(
    (second_left.get(0) -
    0.998046875 * Float::from_double(GRAPH_STEREO_CENTER_GAIN)).abs() <
    Float::from_double(INTEGRATION_BUFFER_EPSILON),
  )
  assert_true(second_left.get(0) > first_left.get(first_left.length() - 1))
}

///|
test "compiled stereo graph mono z^-1 feedback cycle applies batched runtime changes" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_FEEDBACK_SAMPLE_RATE),
    block_size=GRAPH_FEEDBACK_BLOCK_SIZE,
  )
  let patch : @moondsp.Patch[TestKey] = @moondsp.Patch::build_stereo(p => {
    let constant = p.constant(1.0)
    p
    .feedback(fb => {
      (constant + fb).gain(
        GRAPH_FEEDBACK_GAIN,
        bind=@moondsp.ParamBind(Param("feedback", @moondsp.NodeParam::Gain)),
      )
    })
    .pan(
      GRAPH_STEREO_CENTER,
      bind=@moondsp.ParamBind(Param("pan", @moondsp.NodeParam::Position)),
    )
  })
  let compiled = @moondsp.PatchRuntime(patch, context)
  let first_left = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let first_right = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_left = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_right = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)

  compiled.process()

  keep_block(compiled.output().left(), first_left)

  keep_block(compiled.output().right(), first_right)
  assert_true(
    compiled.apply(
      staged(key => compiled.control(key), key => compiled.gate_control(key), [
        (Param("feedback", Gain), GRAPH_FEEDBACK_RETUNED_GAIN),
        (Param("pan", Position), GRAPH_STEREO_HARD_LEFT),
      ]),
    )
    is Applied,
  )
  compiled.process()
  keep_block(compiled.output().left(), second_left)
  keep_block(compiled.output().right(), second_right)

  assert_true(integration_buffer_is_finite_and_bounded(second_left, 1.0))
  assert_true(integration_buffer_is_finite_and_bounded(second_right, 0.0))
  assert_true(
    (second_left.get(0) - 0.4990234375).abs() <
    Float::from_double(INTEGRATION_BUFFER_EPSILON),
  )
  assert_true(
    second_right.all(sample => {
      sample.abs() < Float::from_double(INTEGRATION_BUFFER_EPSILON)
    }),
  )
  assert_true(second_left.get(second_left.length() - 1) < second_left.get(0))
}

///|
test "compiled graph hot swap crossfades between bounded mono graphs" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_FEEDBACK_SAMPLE_RATE),
    block_size=GRAPH_FEEDBACK_BLOCK_SIZE,
  )
  let active : @moondsp.Patch[Unit] = @moondsp.Patch::build(p => {
    p.constant(0.25)
  })
  let replacement : @moondsp.Patch[Unit] = @moondsp.Patch::build(p => {
    p.constant(0.75)
  })
  let hot_swap = @moondsp.PatchRuntime(active, context)
  let first_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let settled_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)

  assert_true(
    try hot_swap.swap(replacement, crossfade_samples=8) catch {
      _ => false
    } noraise {
      _ => true
    },
  )
  hot_swap.process()
  keep_block(hot_swap.output().left(), first_block)
  hot_swap.process()
  keep_block(hot_swap.output().left(), second_block)
  hot_swap.process()
  keep_block(hot_swap.output().left(), settled_block)

  assert_true(integration_buffer_is_finite_and_bounded(first_block, 0.8))
  assert_true(integration_buffer_is_finite_and_bounded(second_block, 0.8))
  assert_true(integration_buffer_is_finite_and_bounded(settled_block, 0.75))
  assert_true(first_block.get(0) == 0.25)
  assert_true(first_block.get(1) > first_block.get(0))
  assert_true(first_block.get(2) > first_block.get(1))
  assert_true(first_block.get(3) > first_block.get(2))
  assert_true(second_block.all(sample => sample == 0.75))
  assert_true(settled_block.all(sample => sample == 0.75))
}

///|
test "compiled stereo graph hot swap preserves bounded stereo output" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_FEEDBACK_SAMPLE_RATE),
    block_size=GRAPH_FEEDBACK_BLOCK_SIZE,
  )
  let active : @moondsp.Patch[Unit] = @moondsp.Patch::build_stereo(p => {
    p.constant(0.25).pan(GRAPH_STEREO_CENTER)
  })
  let replacement : @moondsp.Patch[Unit] = @moondsp.Patch::build_stereo(p => {
    p.constant(0.75).pan(GRAPH_STEREO_CENTER)
  })
  let hot_swap = @moondsp.PatchRuntime(active, context)
  let first_left = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let first_right = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_left = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_right = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let settled_left = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let settled_right = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)

  assert_true(
    try hot_swap.swap(replacement, crossfade_samples=8) catch {
      _ => false
    } noraise {
      _ => true
    },
  )
  hot_swap.process()
  keep_block(hot_swap.output().left(), first_left)
  keep_block(hot_swap.output().right(), first_right)
  hot_swap.process()
  keep_block(hot_swap.output().left(), second_left)
  keep_block(hot_swap.output().right(), second_right)
  hot_swap.process()
  keep_block(hot_swap.output().left(), settled_left)
  keep_block(hot_swap.output().right(), settled_right)

  assert_true(
    integration_buffer_is_finite_and_bounded(
      first_left,
      GRAPH_STEREO_CENTER_GAIN,
    ),
  )
  assert_true(
    integration_buffer_is_finite_and_bounded(
      second_left,
      GRAPH_STEREO_CENTER_GAIN,
    ),
  )
  assert_true(
    integration_buffer_is_finite_and_bounded(
      settled_left,
      GRAPH_STEREO_CENTER_GAIN,
    ),
  )
  assert_true(
    integration_buffers_close(
      first_left,
      first_right,
      INTEGRATION_BUFFER_EPSILON,
    ),
  )
  assert_true(
    integration_buffers_close(
      second_left,
      second_right,
      INTEGRATION_BUFFER_EPSILON,
    ),
  )
  assert_true(
    integration_buffers_close(
      settled_left,
      settled_right,
      INTEGRATION_BUFFER_EPSILON,
    ),
  )
  assert_true(
    first_left.get(0) == 0.25 * Float::from_double(GRAPH_STEREO_CENTER_GAIN),
  )
  assert_true(
    second_left.all(sample => {
      (sample - 0.75 * Float::from_double(GRAPH_STEREO_CENTER_GAIN)).abs() <
      Float::from_double(INTEGRATION_BUFFER_EPSILON)
    }),
  )
  assert_true(
    settled_left.all(sample => {
      (sample - 0.75 * Float::from_double(GRAPH_STEREO_CENTER_GAIN)).abs() <
      Float::from_double(INTEGRATION_BUFFER_EPSILON)
    }),
  )
}

///|
test "compiled graph voice path stays coherent across gates and runtime updates" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_VOICE_SAMPLE_RATE),
    block_size=GRAPH_VOICE_BLOCK_SIZE,
  )
  let patch : @moondsp.Patch[TestKey] = @moondsp.Patch::build(p => {
    let osc = p.oscillator(p.constant(GRAPH_VOICE_FREQ), waveform=Square)
    let env = p.adsr(
      gate=p.gate(Gate("env")),
      attack=0.0,
      decay=0.0,
      sustain=GRAPH_VOICE_SUSTAIN,
      release=GRAPH_VOICE_RELEASE,
    )
    (osc * env)
    .biquad(mode=LowPass, cutoff_hz=GRAPH_VOICE_CUTOFF, q=GRAPH_VOICE_Q)
    .gain(
      GRAPH_VOICE_GAIN,
      bind=@moondsp.ParamBind(Param("gain", @moondsp.NodeParam::Gain)),
    )
    .delay(
      max_delay=GRAPH_VOICE_MAX_DELAY,
      delay=GRAPH_VOICE_DELAY,
      delay_bind=@moondsp.ParamBind(
        Param("delay", @moondsp.NodeParam::DelayTime),
      ),
    )
    .clip(GRAPH_VOICE_CLIP)
  })
  let compiled = @moondsp.PatchRuntime(patch, context)
  let output = @moondsp.AudioBuffer::filled(GRAPH_VOICE_BLOCK_SIZE)

  assert_true(compiled.set_gate(Gate("env"), true) is Applied)
  compiled.process()
  keep_block(compiled.output().left(), output)

  assert_true(
    integration_buffer_is_finite_and_bounded(output, GRAPH_VOICE_CLIP),
  )
  assert_true(integration_any_non_zero(output))

  assert_true(
    compiled.apply(
      staged(key => compiled.control(key), key => compiled.gate_control(key), [
        (Param("gain", Gain), 0.0),
      ]),
    )
    is Applied,
  )
  compiled.process()
  keep_block(compiled.output().left(), output)

  assert_true(
    integration_buffer_is_finite_and_bounded(output, GRAPH_VOICE_CLIP),
  )
  assert_true(integration_any_non_zero(output))
  assert_true(integration_all_zero_from(output, GRAPH_VOICE_DELAY_SAMPLES))

  assert_true(
    compiled.apply(
      staged(key => compiled.control(key), key => compiled.gate_control(key), [
        (Param("gain", Gain), GRAPH_VOICE_GAIN),
      ]),
    )
    is Applied,
  )
  assert_true(
    compiled.apply(
      staged(key => compiled.control(key), key => compiled.gate_control(key), [
        (Param("delay", DelayTime), GRAPH_VOICE_DELAY),
      ]),
    )
    is Applied,
  )
  compiled.process()
  keep_block(compiled.output().left(), output)

  assert_true(
    integration_buffer_is_finite_and_bounded(output, GRAPH_VOICE_CLIP),
  )
  assert_true(integration_any_non_zero(output))

  assert_true(compiled.set_gate(Gate("env"), false) is Applied)
  compiled.process()
  keep_block(compiled.output().left(), output)

  assert_true(
    integration_buffer_is_finite_and_bounded(output, GRAPH_VOICE_CLIP),
  )

  for repeat = 0; repeat < 6; repeat = repeat + 1 {
    compiled.process()
    keep_block(compiled.output().left(), output)
  }

  assert_true(
    integration_buffer_is_finite_and_bounded(
      output,
      GRAPH_VOICE_RELEASE_TAIL_LIMIT,
    ),
  )
}

///|
test "compiled graph control frames apply batched runtime changes per block" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_VOICE_SAMPLE_RATE),
    block_size=GRAPH_VOICE_BLOCK_SIZE,
  )
  let patch : @moondsp.Patch[TestKey] = @moondsp.Patch::build(p => {
    let osc = p.oscillator(p.constant(GRAPH_VOICE_FREQ), waveform=Square)
    let env = p.adsr(
      gate=p.gate(Gate("env")),
      attack=0.0,
      decay=0.0,
      sustain=GRAPH_VOICE_SUSTAIN,
      release=GRAPH_VOICE_RELEASE,
    )
    (osc * env)
    .biquad(mode=LowPass, cutoff_hz=GRAPH_VOICE_CUTOFF, q=GRAPH_VOICE_Q)
    .gain(
      GRAPH_VOICE_GAIN,
      bind=@moondsp.ParamBind(Param("gain", @moondsp.NodeParam::Gain)),
    )
    .delay(
      max_delay=GRAPH_VOICE_MAX_DELAY,
      delay=GRAPH_VOICE_DELAY,
      delay_bind=@moondsp.ParamBind(
        Param("delay", @moondsp.NodeParam::DelayTime),
      ),
    )
    .clip(GRAPH_VOICE_CLIP)
  })
  let compiled = @moondsp.PatchRuntime(patch, context)
  let output = @moondsp.AudioBuffer::filled(GRAPH_VOICE_BLOCK_SIZE)

  assert_true(
    compiled.apply(
      staged(key => compiled.control(key), key => compiled.gate_control(key), [
        (Gate("env"), 1.0),
        (Param("gain", Gain), 0.0),
      ]),
    )
    is Applied,
  )
  compiled.process()
  keep_block(compiled.output().left(), output)

  assert_true(
    integration_buffer_is_finite_and_bounded(output, GRAPH_VOICE_CLIP),
  )
  assert_true(output.all(sample => sample == 0.0))

  assert_true(
    compiled.apply(
      staged(key => compiled.control(key), key => compiled.gate_control(key), [
        (Param("gain", Gain), GRAPH_VOICE_GAIN),
        (Param("delay", DelayTime), 0.0),
      ]),
    )
    is Applied,
  )
  compiled.process()
  keep_block(compiled.output().left(), output)

  assert_true(
    integration_buffer_is_finite_and_bounded(output, GRAPH_VOICE_CLIP),
  )
  assert_true(integration_any_non_zero(output))

  assert_true(
    compiled.apply(
      staged(key => compiled.control(key), key => compiled.gate_control(key), [
        (Gate("env"), 0.0),
      ]),
    )
    is Applied,
  )
  compiled.process()
  keep_block(compiled.output().left(), output)

  assert_true(
    integration_buffer_is_finite_and_bounded(output, GRAPH_VOICE_CLIP),
  )
  assert_true(integration_any_non_zero(output))

  for repeat = 0; repeat < 6; repeat = repeat + 1 {
    compiled.process()
    keep_block(compiled.output().left(), output)
  }

  assert_true(
    integration_buffer_is_finite_and_bounded(
      output,
      GRAPH_VOICE_RELEASE_TAIL_LIMIT,
    ),
  )
}

///|
test "compiled graph multi-source path responds to runtime biquad retune" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_MULTI_SOURCE_SAMPLE_RATE),
    block_size=GRAPH_MULTI_SOURCE_BLOCK_SIZE,
  )
  let patch : @moondsp.Patch[TestKey] = @moondsp.Patch::build(p => {
    let osc = p.oscillator(
      p.constant(GRAPH_MULTI_SOURCE_OSC_FREQ),
      waveform=Triangle,
    )
    let noise = p
      .noise(seed=GRAPH_MULTI_SOURCE_NOISE_SEED)
      .gain(GRAPH_MULTI_SOURCE_NOISE_GAIN)
    (osc + noise)
    .biquad(
      mode=LowPass,
      cutoff_hz=GRAPH_MULTI_SOURCE_CUTOFF,
      q=GRAPH_MULTI_SOURCE_Q,
      cutoff_bind=@moondsp.ParamBind(
        Param("filter", @moondsp.NodeParam::Cutoff),
      ),
    )
    .gain(GRAPH_MULTI_SOURCE_OUTPUT_GAIN)
    .clip(GRAPH_MULTI_SOURCE_CLIP)
  })
  let baseline = @moondsp.PatchRuntime(patch, context)
  let retuned = @moondsp.PatchRuntime(patch, context)
  let baseline_output = @moondsp.AudioBuffer::filled(
    GRAPH_MULTI_SOURCE_BLOCK_SIZE,
  )
  let retuned_output = @moondsp.AudioBuffer::filled(
    GRAPH_MULTI_SOURCE_BLOCK_SIZE,
  )

  baseline.process()

  keep_block(baseline.output().left(), baseline_output)
  retuned.process()
  keep_block(retuned.output().left(), retuned_output)

  assert_true(
    integration_buffer_is_finite_and_bounded(
      baseline_output,
      GRAPH_MULTI_SOURCE_CLIP,
    ),
  )
  assert_true(
    integration_buffer_is_finite_and_bounded(
      retuned_output,
      GRAPH_MULTI_SOURCE_CLIP,
    ),
  )
  assert_true(integration_any_non_zero(baseline_output))
  assert_true(integration_any_non_zero(retuned_output))
  assert_true(
    integration_buffers_close(
      baseline_output,
      retuned_output,
      INTEGRATION_BUFFER_EPSILON,
    ),
  )

  assert_true(
    retuned.apply(
      staged(key => retuned.control(key), key => retuned.gate_control(key), [
        (Param("filter", Cutoff), GRAPH_MULTI_SOURCE_RETUNED_CUTOFF),
      ]),
    )
    is Applied,
  )

  baseline.process()

  keep_block(baseline.output().left(), baseline_output)
  retuned.process()
  keep_block(retuned.output().left(), retuned_output)

  assert_true(
    integration_buffer_is_finite_and_bounded(
      baseline_output,
      GRAPH_MULTI_SOURCE_CLIP,
    ),
  )
  assert_true(
    integration_buffer_is_finite_and_bounded(
      retuned_output,
      GRAPH_MULTI_SOURCE_CLIP,
    ),
  )
  assert_true(integration_any_non_zero(baseline_output))
  assert_true(integration_any_non_zero(retuned_output))
  assert_false(
    integration_buffers_close(
      baseline_output,
      retuned_output,
      INTEGRATION_BUFFER_EPSILON,
    ),
  )
}

///|
test "compiled graph runtime high-pass retune changes output directionally" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_HIGHPASS_SAMPLE_RATE),
    block_size=GRAPH_HIGHPASS_BLOCK_SIZE,
  )
  let patch : @moondsp.Patch[TestKey] = @moondsp.Patch::build(p => {
    p
    .oscillator(p.constant(GRAPH_HIGHPASS_FREQ), waveform=Sine)
    .biquad(
      mode=HighPass,
      cutoff_hz=GRAPH_HIGHPASS_INITIAL_CUTOFF,
      q=GRAPH_HIGHPASS_Q,
      cutoff_bind=@moondsp.ParamBind(
        Param("filter", @moondsp.NodeParam::Cutoff),
      ),
    )
    .clip(GRAPH_HIGHPASS_CLIP)
  })
  let baseline = @moondsp.PatchRuntime(patch, context)
  let retuned = @moondsp.PatchRuntime(patch, context)
  let baseline_output = @moondsp.AudioBuffer::filled(GRAPH_HIGHPASS_BLOCK_SIZE)
  let retuned_output = @moondsp.AudioBuffer::filled(GRAPH_HIGHPASS_BLOCK_SIZE)

  baseline.process()

  keep_block(baseline.output().left(), baseline_output)
  retuned.process()
  keep_block(retuned.output().left(), retuned_output)

  assert_true(
    retuned.apply(
      staged(key => retuned.control(key), key => retuned.gate_control(key), [
        (Param("filter", Cutoff), GRAPH_HIGHPASS_RETUNED_CUTOFF),
      ]),
    )
    is Applied,
  )

  baseline.process()

  keep_block(baseline.output().left(), baseline_output)
  retuned.process()
  keep_block(retuned.output().left(), retuned_output)

  assert_true(
    integration_buffer_is_finite_and_bounded(
      baseline_output,
      GRAPH_HIGHPASS_CLIP,
    ),
  )
  assert_true(
    integration_buffer_is_finite_and_bounded(
      retuned_output,
      GRAPH_HIGHPASS_CLIP,
    ),
  )
  assert_true(integration_any_non_zero(baseline_output))
  assert_true(integration_any_non_zero(retuned_output))
  assert_false(
    integration_buffers_close(
      baseline_output,
      retuned_output,
      INTEGRATION_BUFFER_EPSILON,
    ),
  )
  assert_true(
    integration_abs_sum(retuned_output) > integration_abs_sum(baseline_output),
  )
}

///|
test "compiled graph runtime band-pass retune changes output" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_BANDPASS_SAMPLE_RATE),
    block_size=GRAPH_BANDPASS_BLOCK_SIZE,
  )
  let patch : @moondsp.Patch[TestKey] = @moondsp.Patch::build(p => {
    p
    .oscillator(p.constant(GRAPH_BANDPASS_FREQ), waveform=Sine)
    .biquad(
      mode=BandPass,
      cutoff_hz=GRAPH_BANDPASS_INITIAL_CUTOFF,
      q=GRAPH_BANDPASS_Q,
      cutoff_bind=@moondsp.ParamBind(
        Param("filter", @moondsp.NodeParam::Cutoff),
      ),
    )
    .clip(GRAPH_BANDPASS_CLIP)
  })
  let baseline = @moondsp.PatchRuntime(patch, context)
  let retuned = @moondsp.PatchRuntime(patch, context)
  let baseline_output = @moondsp.AudioBuffer::filled(GRAPH_BANDPASS_BLOCK_SIZE)
  let retuned_output = @moondsp.AudioBuffer::filled(GRAPH_BANDPASS_BLOCK_SIZE)

  baseline.process()

  keep_block(baseline.output().left(), baseline_output)
  retuned.process()
  keep_block(retuned.output().left(), retuned_output)

  assert_true(
    retuned.apply(
      staged(key => retuned.control(key), key => retuned.gate_control(key), [
        (Param("filter", Cutoff), GRAPH_BANDPASS_RETUNED_CUTOFF),
      ]),
    )
    is Applied,
  )

  baseline.process()

  keep_block(baseline.output().left(), baseline_output)
  retuned.process()
  keep_block(retuned.output().left(), retuned_output)

  assert_true(
    integration_buffer_is_finite_and_bounded(
      baseline_output,
      GRAPH_BANDPASS_CLIP,
    ),
  )
  assert_true(
    integration_buffer_is_finite_and_bounded(
      retuned_output,
      GRAPH_BANDPASS_CLIP,
    ),
  )
  assert_true(integration_any_non_zero(baseline_output))
  assert_true(integration_any_non_zero(retuned_output))
  assert_false(
    integration_buffers_close(
      baseline_output,
      retuned_output,
      INTEGRATION_BUFFER_EPSILON,
    ),
  )
  assert_true(
    integration_abs_sum(retuned_output) > integration_abs_sum(baseline_output),
  )
}

///|
test "exit deliverable compiles and produces non-zero output" {
  let patch : @moondsp.Patch[Unit] = @moondsp.Patch::build(p => {
    let lfo = p.sine(p.constant(2.0)).map_bipolar(min=200.0, max=400.0)
    p.oscillator(lfo, waveform=Sine).lowpass(cutoff_hz=800.0, q=1.0).gain(0.3)
  })
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let compiled = @moondsp.PatchRuntime(patch, ctx)
  let buf = @moondsp.AudioBuffer::filled(128)
  compiled.process()
  keep_block(compiled.output().left(), buf)
  let has_nonzero = for i in 0..<128 {
    if buf.get(i) != 0.0 {
      break true
    }
  } nobreak {
    false
  }
  assert_true(has_nonzero)
}

///|
fn integration_apply_modulation(
  signal : @moondsp.AudioBuffer,
  modulation : @moondsp.AudioBuffer,
) -> Unit {
  let sample_count = if signal.length() < modulation.length() {
    signal.length()
  } else {
    modulation.length()
  }

  for index = 0; index < sample_count; index = index + 1 {
    signal.set(index, signal.get(index) * modulation.get(index))
  }
}

///|
/// A gain for the smoother: tests build it only from finite values.
#derive(Eq, Compare)
struct IntegrationGain(Double)

///|
impl @moondsp.Smoothable for IntegrationGain with fn toward(
  current,
  target,
  keep,
) {
  IntegrationGain(keep * current.0 + (1.0 - keep) * target.0)
}

///|
fn integration_scale(signal : @moondsp.AudioBuffer, amount : Double) -> Unit {
  for index in 0..<signal.length() {
    signal.set(index, signal.get(index) * Float::from_double(amount))
  }
}

///|
fn integration_apply_smoothed_gain(
  signal : @moondsp.AudioBuffer,
  smoother : @moondsp.ParamSmoother[IntegrationGain],
) -> Unit {
  for index = 0; index < signal.length(); index = index + 1 {
    signal.set(index, signal.get(index) * Float::from_double(smoother.tick().0))
  }
}

///|
fn integration_any_non_zero(buffer : @moondsp.AudioBuffer) -> Bool {
  buffer.any(sample => sample != 0.0)
}

///|
fn integration_copy_samples(
  buffer : @moondsp.AudioBuffer,
) -> FixedArray[Double] {
  let copy = FixedArray::make(buffer.length(), 0.0)
  for index = 0; index < buffer.length(); index = index + 1 {
    copy[index] = buffer.get(index).to_double()
  }
  copy
}

///|
fn integration_buffer_differs_from_fixed_array(
  buffer : @moondsp.AudioBuffer,
  baseline : FixedArray[Double],
) -> Bool {
  let sample_count = if buffer.length() < baseline.length() {
    buffer.length()
  } else {
    baseline.length()
  }

  for index = 0; index < sample_count; index = index + 1 {
    if buffer.get(index).to_double() != baseline[index] {
      return true
    }
  }

  buffer.length() != baseline.length()
}

///|
fn integration_buffers_close(
  left : @moondsp.AudioBuffer,
  right : @moondsp.AudioBuffer,
  epsilon : Double,
) -> Bool {
  let sample_count = if left.length() < right.length() {
    left.length()
  } else {
    right.length()
  }

  for index = 0; index < sample_count; index = index + 1 {
    if (left.get(index) - right.get(index)).abs() > Float::from_double(epsilon) {
      return false
    }
  }

  left.length() == right.length()
}

///|
fn integration_all_zero_from(
  buffer : @moondsp.AudioBuffer,
  start : Int32,
) -> Bool {
  let bounded_start = if start < 0 {
    0
  } else if start > buffer.length() {
    buffer.length()
  } else {
    start
  }

  for index = bounded_start; index < buffer.length(); index = index + 1 {
    if buffer.get(index) != 0.0 {
      return false
    }
  }

  true
}

///|
fn integration_buffer_is_finite_and_bounded(
  buffer : @moondsp.AudioBuffer,
  limit : Double,
) -> Bool {
  buffer.all(sample => {
    !sample.is_nan() &&
    !sample.is_inf() &&
    sample >= -Float::from_double(limit) &&
    sample <= Float::from_double(limit)
  })
}

///|
fn integration_abs_sum(buffer : @moondsp.AudioBuffer) -> Double {
  let total = for index in 0..<buffer.length(); sum = 0.0 {
    continue sum + buffer.get(index).abs().to_double()
  } nobreak {
    sum
  }
  total
}

///|
/// Copy the block `rendered` holds into `block`, which outlives the next
/// `process`.
fn keep_block(
  rendered : ArrayView[Float],
  block : @moondsp.AudioBuffer,
) -> Unit {
  for i in 0..<block.length() {
    block.set(i, rendered[i])
  }
}
