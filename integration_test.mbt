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

  filter.update(
    @moondsp.BiquadMode::LowPass,
    @moondsp.CutoffFrequency(1200.0, context.sample_rate()),
    @moondsp.QFactor(0.707),
  )

  env.gate_on()
  osc.process_waveform(
    context~,
    output=signal,
    waveform=@moondsp.Waveform::Saw,
    step=@moondsp.PhaseStep(220.0, context.sample_rate()),
  )
  env.process(context, envelope)
  integration_apply_modulation(signal, envelope)
  filter.process(context, signal)
  integration_scale(signal, 0.8)

  assert_true(integration_buffer_is_finite_and_bounded(signal, 1.0))
  assert_true(integration_any_non_zero(signal))

  delay.process(context, signal)

  assert_true(integration_buffer_is_finite_and_bounded(signal, 1.0))
  assert_true(integration_any_non_zero(signal))
  assert_true(env.stage() is @moondsp.EnvStage::Sustain)

  env.gate_off()
  osc.process_waveform(
    context~,
    output=signal,
    waveform=@moondsp.Waveform::Saw,
    step=@moondsp.PhaseStep(220.0, context.sample_rate()),
  )
  env.process(context, envelope)
  integration_apply_modulation(signal, envelope)
  filter.process(context, signal)
  integration_scale(signal, 0.8)

  assert_true(integration_buffer_is_finite_and_bounded(signal, 1.0))
  assert_true(integration_any_non_zero(signal))

  delay.process(context, signal)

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

  filter.update(
    @moondsp.BiquadMode::HighPass,
    @moondsp.CutoffFrequency(800.0, context.sample_rate()),
    @moondsp.QFactor(0.707),
  )

  osc.process_waveform(
    context~,
    output=tone,
    waveform=@moondsp.Waveform::Triangle,
    step=@moondsp.PhaseStep(110.0, context.sample_rate()),
  )
  let tone_before_mix = integration_copy_samples(tone)
  noise.process(context, noise_bus)
  filter.process(context, noise_bus)

  smoother.set_target(IntegrationGain(0.5))
  integration_apply_smoothed_gain(noise_bus, smoother)

  assert_true(integration_buffer_is_finite_and_bounded(noise_bus, 1.0))
  assert_true(integration_any_non_zero(noise_bus))

  tone.mix_from(context, noise_bus)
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

  filter.update(
    @moondsp.BiquadMode::BandPass,
    @moondsp.CutoffFrequency(900.0, context.sample_rate()),
    @moondsp.QFactor(0.9),
  )

  env.gate_on()
  osc.process_waveform(
    context~,
    output=mono,
    waveform=@moondsp.Waveform::Triangle,
    step=@moondsp.PhaseStep(330.0, context.sample_rate()),
  )
  env.process(context, envelope)
  integration_apply_modulation(mono, envelope)
  filter.process(context, mono)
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
  let nodes = @moondsp.GraphDocument::of([
    (
      "osc",
      @moondsp.DspNode::oscillator(
        @moondsp.Waveform::Triangle,
        GRAPH_STEREO_FREQ,
      ),
    ),
    ("gain", @moondsp.DspNode::gain("osc", GRAPH_STEREO_GAIN)),
    ("pan", @moondsp.DspNode::pan("gain", GRAPH_STEREO_CENTER)),
    ("post", @moondsp.DspNode::gain("pan", GRAPH_STEREO_POST_GAIN)),
    ("clip", @moondsp.DspNode::clip("post", GRAPH_STEREO_CLIP)),
    ("out", @moondsp.DspNode::output("clip")),
  ])
  let compiled = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(nodes), [Param("pan", Position)]),
    context,
  )
  let left_output = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)
  let right_output = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)

  compiled.process(context)

  keep_block(compiled.left(), left_output)

  keep_block(compiled.right(), right_output)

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
    compiled.set_all(
      staged(key => compiled.slot(key), [
        (Param("pan", Position), GRAPH_STEREO_HARD_LEFT),
      ]),
    )
    is None,
  )
  compiled.process(context)
  keep_block(compiled.left(), left_output)
  keep_block(compiled.right(), right_output)

  assert_true(
    integration_buffer_is_finite_and_bounded(left_output, GRAPH_STEREO_CLIP),
  )
  assert_true(
    integration_buffer_is_finite_and_bounded(right_output, GRAPH_STEREO_CLIP),
  )
  assert_true(integration_any_non_zero(left_output))
  assert_true(right_output.every(sample => sample == 0.0))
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
  let nodes = @moondsp.GraphDocument::of([
    (
      "osc",
      @moondsp.DspNode::oscillator(
        @moondsp.Waveform::Triangle,
        GRAPH_STEREO_FREQ,
      ),
    ),
    ("gain", @moondsp.DspNode::gain("osc", GRAPH_STEREO_GAIN)),
    ("pan", @moondsp.DspNode::pan("gain", GRAPH_STEREO_CENTER)),
    ("post", @moondsp.DspNode::gain("pan", GRAPH_STEREO_POST_GAIN)),
    ("clip", @moondsp.DspNode::clip("post", GRAPH_STEREO_CLIP)),
    ("out", @moondsp.DspNode::output("clip")),
  ])
  let compiled = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(nodes), [
      Param("gain", Amount),
      Param("pan", Position),
      Param("post", Amount),
      Param("clip", Threshold),
    ]),
    context,
  )
  let left_output = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)
  let right_output = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)

  assert_true(
    compiled.set_all(
      staged(key => compiled.slot(key), [
        (Param("gain", Amount), GRAPH_STEREO_BATCH_GAIN),
        (Param("pan", Position), GRAPH_STEREO_HARD_LEFT),
        (Param("post", Amount), HALF_GAIN),
      ]),
    )
    is None,
  )
  compiled.process(context)
  keep_block(compiled.left(), left_output)
  keep_block(compiled.right(), right_output)

  assert_true(integration_buffer_is_finite_and_bounded(left_output, HALF_GAIN))
  assert_true(integration_buffer_is_finite_and_bounded(right_output, HALF_GAIN))
  assert_true(integration_any_non_zero(left_output))
  assert_true(right_output.every(sample => sample == 0.0))
  assert_true(
    integration_abs_sum(left_output) > integration_abs_sum(right_output),
  )

  assert_true(
    compiled.set_all(
      staged(key => compiled.slot(key), [
        (Param("pan", Position), GRAPH_STEREO_CENTER),
        (Param("pan", Position), GRAPH_STEREO_HARD_RIGHT),
        (Param("clip", Threshold), GRAPH_STEREO_CLIP),
      ]),
    )
    is None,
  )
  compiled.process(context)
  keep_block(compiled.left(), left_output)
  keep_block(compiled.right(), right_output)

  assert_true(
    integration_buffer_is_finite_and_bounded(left_output, GRAPH_STEREO_CLIP),
  )
  assert_true(
    integration_buffer_is_finite_and_bounded(right_output, GRAPH_STEREO_CLIP),
  )
  assert_true(left_output.every(sample => sample == 0.0))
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
  let baseline_nodes = @moondsp.GraphDocument::of([
    (
      "osc",
      @moondsp.DspNode::oscillator(
        @moondsp.Waveform::Triangle,
        GRAPH_STEREO_FREQ,
      ),
    ),
    ("pan", @moondsp.DspNode::pan("osc", GRAPH_STEREO_CENTER)),
    (
      "filter",
      @moondsp.DspNode::biquad(
        input="pan",
        mode=@moondsp.BiquadMode::LowPass,
        cutoff_hz=GRAPH_STEREO_FILTER_INITIAL_CUTOFF,
        q=GRAPH_STEREO_FILTER_Q,
      ),
    ),
    ("post", @moondsp.DspNode::gain("filter", GRAPH_STEREO_POST_GAIN)),
    ("clip", @moondsp.DspNode::clip("post", GRAPH_STEREO_CLIP)),
    ("out", @moondsp.DspNode::output("clip")),
  ])
  let baseline = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(baseline_nodes), [
      Param("filter", Cutoff),
    ]),
    context,
  )
  let retuned = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(baseline_nodes), [
      Param("filter", Cutoff),
    ]),
    context,
  )
  let baseline_left = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)
  let baseline_right = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)
  let retuned_left = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)
  let retuned_right = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)

  baseline.process(context)

  keep_block(baseline.left(), baseline_left)

  keep_block(baseline.right(), baseline_right)
  retuned.process(context)
  keep_block(retuned.left(), retuned_left)
  keep_block(retuned.right(), retuned_right)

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
    retuned.set_all(
      staged(key => retuned.slot(key), [
        (Param("filter", Cutoff), GRAPH_STEREO_FILTER_RETUNED_CUTOFF),
      ]),
    )
    is None,
  )
  retuned.process(context)
  keep_block(retuned.left(), retuned_left)
  keep_block(retuned.right(), retuned_right)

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
  let nodes = @moondsp.GraphDocument::of([
    ("constant", @moondsp.DspNode::constant(1.0)),
    ("pan", @moondsp.DspNode::pan("constant", GRAPH_STEREO_CENTER)),
    (
      "delay",
      @moondsp.DspNode::delay(
        input="pan",
        max_delay=graph_stereo_max_delay,
        delay=graph_stereo_delay,
      ),
    ),
    ("out", @moondsp.DspNode::output("delay")),
  ])
  let baseline = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(nodes), [Param("delay", DelayTime)]),
    context,
  )
  let retuned = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(nodes), [Param("delay", DelayTime)]),
    context,
  )
  let baseline_left = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)
  let baseline_right = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)
  let retuned_left = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)
  let retuned_right = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)

  baseline.process(context)

  keep_block(baseline.left(), baseline_left)

  keep_block(baseline.right(), baseline_right)
  assert_true(
    retuned.set_all(
      staged(key => retuned.slot(key), [(Param("delay", DelayTime), 0.0)]),
    )
    is None,
  )
  retuned.process(context)
  keep_block(retuned.left(), retuned_left)
  keep_block(retuned.right(), retuned_right)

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
  let nodes = @moondsp.GraphDocument::of([
    ("constant", @moondsp.DspNode::constant(1.0)),
    ("pan", @moondsp.DspNode::pan("constant", GRAPH_STEREO_CENTER)),
    (
      "delay",
      @moondsp.DspNode::delay(
        input="pan",
        max_delay=graph_stereo_max_delay,
        delay=graph_stereo_delay,
      ),
    ),
    ("out", @moondsp.DspNode::output("delay")),
  ])
  let baseline = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(nodes), [Param("delay", Feedback)]),
    context,
  )
  let retuned = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(nodes), [Param("delay", Feedback)]),
    context,
  )
  let baseline_left = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)
  let baseline_right = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)
  let retuned_left = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)
  let retuned_right = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)

  baseline.process(context)

  keep_block(baseline.left(), baseline_left)

  keep_block(baseline.right(), baseline_right)
  retuned.process(context)
  keep_block(retuned.left(), retuned_left)
  keep_block(retuned.right(), retuned_right)
  assert_true(
    retuned.set_all(
      staged(key => retuned.slot(key), [
        (Param("delay", Feedback), GRAPH_STEREO_DELAY_FEEDBACK),
      ]),
    )
    is None,
  )
  baseline.process(context)
  keep_block(baseline.left(), baseline_left)
  keep_block(baseline.right(), baseline_right)
  retuned.process(context)
  keep_block(retuned.left(), retuned_left)
  keep_block(retuned.right(), retuned_right)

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
  let stereo_nodes = @moondsp.GraphDocument::of([
    ("constant", @moondsp.DspNode::constant(1.0)),
    ("pan", @moondsp.DspNode::pan("constant", GRAPH_STEREO_CENTER)),
    (
      "delay",
      @moondsp.DspNode::delay(
        input="pan",
        max_delay=graph_stereo_max_delay,
        delay=graph_stereo_delay,
      ),
    ),
    ("mixdown", @moondsp.DspNode::stereo_mixdown("delay")),
    ("out", @moondsp.DspNode::output("mixdown")),
  ])
  let mono_nodes = @moondsp.GraphDocument::of([
    ("constant", @moondsp.DspNode::constant(GRAPH_STEREO_CENTER_GAIN)),
    (
      "delay",
      @moondsp.DspNode::delay(
        input="constant",
        max_delay=graph_stereo_max_delay,
        delay=graph_stereo_delay,
      ),
    ),
    ("out", @moondsp.DspNode::output("delay")),
  ])
  let stereo_mixdown = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(stereo_nodes), []),
    context,
  )
  let mono = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(mono_nodes), []),
    context,
  )
  let stereo_mixdown_output = @moondsp.AudioBuffer::filled(
    GRAPH_STEREO_BLOCK_SIZE,
  )
  let mono_output = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)

  stereo_mixdown.process(context)

  keep_block(stereo_mixdown.left(), stereo_mixdown_output)
  mono.process(context)
  keep_block(mono.left(), mono_output)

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
  let stereo_nodes = @moondsp.GraphDocument::of([
    (
      "osc",
      @moondsp.DspNode::oscillator(
        @moondsp.Waveform::Triangle,
        GRAPH_STEREO_FREQ,
      ),
    ),
    ("gain", @moondsp.DspNode::gain("osc", GRAPH_STEREO_GAIN)),
    ("pan", @moondsp.DspNode::pan("gain", GRAPH_STEREO_CENTER)),
    ("post", @moondsp.DspNode::gain("pan", GRAPH_STEREO_POST_GAIN)),
    ("clip", @moondsp.DspNode::clip("post", 1.0)),
    ("mixdown", @moondsp.DspNode::stereo_mixdown("clip")),
    ("out", @moondsp.DspNode::output("mixdown")),
  ])
  let mono_nodes = @moondsp.GraphDocument::of([
    (
      "osc",
      @moondsp.DspNode::oscillator(
        @moondsp.Waveform::Triangle,
        GRAPH_STEREO_FREQ,
      ),
    ),
    ("gain", @moondsp.DspNode::gain("osc", mono_gain)),
    ("clip", @moondsp.DspNode::clip("gain", 1.0)),
    ("out", @moondsp.DspNode::output("clip")),
  ])
  let stereo_mixdown = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(stereo_nodes), []),
    context,
  )
  let mono = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(mono_nodes), []),
    context,
  )
  let stereo_mixdown_output = @moondsp.AudioBuffer::filled(
    GRAPH_STEREO_BLOCK_SIZE,
  )
  let mono_output = @moondsp.AudioBuffer::filled(GRAPH_STEREO_BLOCK_SIZE)

  stereo_mixdown.process(context)

  keep_block(stereo_mixdown.left(), stereo_mixdown_output)
  mono.process(context)
  keep_block(mono.left(), mono_output)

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
  let nodes = @moondsp.GraphDocument::of([
    ("constant", @moondsp.DspNode::constant(1.0)),
    ("mix", @moondsp.DspNode::mix("constant", "feedback")),
    ("feedback", @moondsp.DspNode::gain("mix", GRAPH_FEEDBACK_GAIN)),
    ("out", @moondsp.DspNode::output("feedback")),
  ])
  let compiled = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(nodes), []),
    context,
  )
  let first_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)

  compiled.process(context)

  keep_block(compiled.left(), first_block)
  compiled.process(context)
  keep_block(compiled.left(), second_block)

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
  let nodes = @moondsp.GraphDocument::of([
    ("constant", @moondsp.DspNode::constant(1.0)),
    ("mix", @moondsp.DspNode::mix("constant", "feedback")),
    ("feedback", @moondsp.DspNode::gain("mix", GRAPH_FEEDBACK_GAIN)),
    ("out", @moondsp.DspNode::output("feedback")),
  ])
  let compiled = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(nodes), [
      Param("constant", Value),
      Param("feedback", Amount),
    ]),
    context,
  )
  let first_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)

  compiled.process(context)

  keep_block(compiled.left(), first_block)
  assert_true(
    compiled.set_all(
      staged(key => compiled.slot(key), [
        (Param("constant", Value), GRAPH_FEEDBACK_RETUNED_CONSTANT),
        (Param("feedback", Amount), GRAPH_FEEDBACK_RETUNED_GAIN),
      ]),
    )
    is None,
  )
  compiled.process(context)
  keep_block(compiled.left(), second_block)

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
  let nodes = @moondsp.GraphDocument::of([
    ("constant", @moondsp.DspNode::constant(1.0)),
    ("mix", @moondsp.DspNode::mix("constant", "feedback")),
    ("feedback", @moondsp.DspNode::gain("mix", GRAPH_FEEDBACK_GAIN)),
    ("pan", @moondsp.DspNode::pan("feedback", GRAPH_STEREO_CENTER)),
    ("out", @moondsp.DspNode::output("pan")),
  ])
  let compiled = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(nodes), []),
    context,
  )
  let first_left = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let first_right = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_left = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_right = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)

  compiled.process(context)

  keep_block(compiled.left(), first_left)

  keep_block(compiled.right(), first_right)
  compiled.process(context)
  keep_block(compiled.left(), second_left)
  keep_block(compiled.right(), second_right)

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
  let nodes = @moondsp.GraphDocument::of([
    ("constant", @moondsp.DspNode::constant(1.0)),
    ("mix", @moondsp.DspNode::mix("constant", "feedback")),
    ("feedback", @moondsp.DspNode::gain("mix", GRAPH_FEEDBACK_GAIN)),
    ("pan", @moondsp.DspNode::pan("feedback", GRAPH_STEREO_CENTER)),
    ("out", @moondsp.DspNode::output("pan")),
  ])
  let compiled = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(nodes), [
      Param("feedback", Amount),
      Param("pan", Position),
    ]),
    context,
  )
  let first_left = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let first_right = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_left = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_right = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)

  compiled.process(context)

  keep_block(compiled.left(), first_left)

  keep_block(compiled.right(), first_right)
  assert_true(
    compiled.set_all(
      staged(key => compiled.slot(key), [
        (Param("feedback", Amount), GRAPH_FEEDBACK_RETUNED_GAIN),
        (Param("pan", Position), GRAPH_STEREO_HARD_LEFT),
      ]),
    )
    is None,
  )
  compiled.process(context)
  keep_block(compiled.left(), second_left)
  keep_block(compiled.right(), second_right)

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
  let active = @moondsp.Dsp::compile(
    keyed(
      @moondsp.AnalyzedGraph::analyze(
        @moondsp.GraphDocument::of([
          ("constant", @moondsp.DspNode::constant(0.25)),
          ("out", @moondsp.DspNode::output("constant")),
        ]),
      ),
      [],
    ),
    context,
  )
  let replacement = @moondsp.Dsp::compile(
    keyed(
      @moondsp.AnalyzedGraph::analyze(
        @moondsp.GraphDocument::of([
          ("constant", @moondsp.DspNode::constant(0.75)),
          ("out", @moondsp.DspNode::output("constant")),
        ]),
      ),
      [],
    ),
    context,
  )
  let hot_swap = @moondsp.DspHotSwap::from_graph(active, crossfade_samples=8)
  let first_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let settled_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)

  assert_true(
    try hot_swap.queue_swap(replacement) catch {
      _ => false
    } noraise {
      _ => true
    },
  )
  hot_swap.process(context)
  keep_block(hot_swap.left(), first_block)
  hot_swap.process(context)
  keep_block(hot_swap.left(), second_block)
  hot_swap.process(context)
  keep_block(hot_swap.left(), settled_block)

  assert_true(integration_buffer_is_finite_and_bounded(first_block, 0.8))
  assert_true(integration_buffer_is_finite_and_bounded(second_block, 0.8))
  assert_true(integration_buffer_is_finite_and_bounded(settled_block, 0.75))
  assert_true(first_block.get(0) == 0.25)
  assert_true(first_block.get(1) > first_block.get(0))
  assert_true(first_block.get(2) > first_block.get(1))
  assert_true(first_block.get(3) > first_block.get(2))
  assert_true(second_block.every(sample => sample == 0.75))
  assert_true(settled_block.every(sample => sample == 0.75))
}

///|
test "compiled graph topology edit crossfades rebuilt mono graphs" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_FEEDBACK_SAMPLE_RATE),
    block_size=GRAPH_FEEDBACK_BLOCK_SIZE,
  )
  let topology = @moondsp.DspTopologyController::from_document(
    @moondsp.GraphDocument::of([
      ("constant", @moondsp.DspNode::constant(1.0)),
      ("gain", @moondsp.DspNode::gain("constant", 0.25)),
      ("out", @moondsp.DspNode::output("gain")),
    ]),
    bindings_of([Param("gain", Amount)]),
    context,
    crossfade_samples=8,
  )
  let first_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let settled_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)

  assert_true(
    try
      topology.queue_topology_edit(
        @moondsp.GraphTopologyEdit::Replace(
          "gain",
          @moondsp.DspNode::gain("constant", 0.75),
        ),
      )
    catch {
      _ => false
    } noraise {
      _ => true
    },
  )
  assert_true(
    topology.set_all(
      staged(key => topology.slot(key), [(Param("gain", Amount), HALF_GAIN)]),
    )
    is None,
  )
  topology.process(context)
  keep_block(topology.left(), first_block)
  topology.process(context)
  keep_block(topology.left(), second_block)
  topology.process(context)
  keep_block(topology.left(), settled_block)

  assert_true(
    integration_buffer_is_finite_and_bounded(first_block, HALF_GAIN * 1.5),
  )
  assert_true(
    integration_buffer_is_finite_and_bounded(second_block, HALF_GAIN * 1.5),
  )
  assert_true(
    integration_buffer_is_finite_and_bounded(settled_block, HALF_GAIN),
  )
  assert_true(first_block.get(0) == Float::from_double(HALF_GAIN))
  assert_true(second_block.get(0) >= Float::from_double(HALF_GAIN))
  assert_true(
    settled_block.every(sample => sample == Float::from_double(HALF_GAIN)),
  )
}

///|
test "compiled graph topology edit rewires rebuilt mono graphs" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_FEEDBACK_SAMPLE_RATE),
    block_size=GRAPH_FEEDBACK_BLOCK_SIZE,
  )
  let topology = @moondsp.DspTopologyController::from_document(
    @moondsp.GraphDocument::of([
      ("constant_a", @moondsp.DspNode::constant(2.0)),
      ("constant_b", @moondsp.DspNode::constant(1.0)),
      ("gain_a", @moondsp.DspNode::gain("constant_a", HALF_GAIN)),
      ("gain_b", @moondsp.DspNode::gain("constant_b", HALF_GAIN)),
      ("mix_a", @moondsp.DspNode::mix("gain_a", "gain_b")),
      ("mix_b", @moondsp.DspNode::mix("mix_a", "gain_b")),
      ("out", @moondsp.DspNode::output("mix_b")),
    ]),
    bindings_of([]),
    context,
    crossfade_samples=8,
  )
  let first_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let settled_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)

  assert_true(
    try
      topology.queue_topology_edit(
        @moondsp.GraphTopologyEdit::Replace(
          "mix_a",
          @moondsp.DspNode::mix("gain_a", "constant_a"),
        ),
      )
    catch {
      _ => false
    } noraise {
      _ => true
    },
  )
  topology.process(context)
  keep_block(topology.left(), first_block)
  topology.process(context)
  keep_block(topology.left(), second_block)
  topology.process(context)
  keep_block(topology.left(), settled_block)

  assert_true(integration_buffer_is_finite_and_bounded(first_block, 4.1))
  assert_true(integration_buffer_is_finite_and_bounded(second_block, 4.1))
  assert_true(integration_buffer_is_finite_and_bounded(settled_block, 3.5))
  assert_true(first_block.get(0) == 2.0)
  assert_true(second_block.get(0) >= 2.0)
  assert_true(settled_block.every(sample => sample == 3.5))
}

///|
test "compiled graph topology edit inserts rebuilt mono graphs" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_FEEDBACK_SAMPLE_RATE),
    block_size=GRAPH_FEEDBACK_BLOCK_SIZE,
  )
  let topology = @moondsp.DspTopologyController::from_document(
    @moondsp.GraphDocument::of([
      ("constant", @moondsp.DspNode::constant(1.0)),
      ("out", @moondsp.DspNode::output("constant")),
    ]),
    bindings_of([]),
    context,
    crossfade_samples=8,
  )
  let first_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let settled_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)

  assert_true(
    try
      topology.queue_topology_edits([
        @moondsp.GraphTopologyEdit::Insert(
          "gain",
          @moondsp.DspNode::gain("constant", HALF_GAIN),
        ),
        @moondsp.GraphTopologyEdit::Replace(
          "out",
          @moondsp.DspNode::output("gain"),
        ),
      ])
    catch {
      _ => false
    } noraise {
      _ => true
    },
  )
  topology.process(context)
  keep_block(topology.left(), first_block)
  topology.process(context)
  keep_block(topology.left(), second_block)
  topology.process(context)
  keep_block(topology.left(), settled_block)

  assert_true(integration_buffer_is_finite_and_bounded(first_block, 1.2))
  assert_true(integration_buffer_is_finite_and_bounded(second_block, 1.2))
  assert_true(
    integration_buffer_is_finite_and_bounded(settled_block, HALF_GAIN),
  )
  assert_true(first_block.get(0) == 1.0)
  assert_true(second_block.get(0) >= Float::from_double(HALF_GAIN))
  assert_true(
    settled_block.every(sample => sample == Float::from_double(HALF_GAIN)),
  )
}

///|
test "compiled graph topology edit deletes rebuilt mono graphs" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_FEEDBACK_SAMPLE_RATE),
    block_size=GRAPH_FEEDBACK_BLOCK_SIZE,
  )
  let topology = @moondsp.DspTopologyController::from_document(
    @moondsp.GraphDocument::of([
      ("constant", @moondsp.DspNode::constant(1.0)),
      ("gain", @moondsp.DspNode::gain("constant", HALF_GAIN)),
      ("out", @moondsp.DspNode::output("gain")),
    ]),
    bindings_of([]),
    context,
    crossfade_samples=8,
  )
  let first_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let settled_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)

  assert_true(
    try
      topology.queue_topology_edit(@moondsp.GraphTopologyEdit::Delete("gain"))
    catch {
      _ => false
    } noraise {
      _ => true
    },
  )
  topology.process(context)
  keep_block(topology.left(), first_block)
  topology.process(context)
  keep_block(topology.left(), second_block)
  topology.process(context)
  keep_block(topology.left(), settled_block)

  assert_true(integration_buffer_is_finite_and_bounded(first_block, 1.2))
  assert_true(integration_buffer_is_finite_and_bounded(second_block, 1.2))
  assert_true(integration_buffer_is_finite_and_bounded(settled_block, 1.0))
  assert_true(first_block.get(0) == Float::from_double(HALF_GAIN))
  assert_true(second_block.get(0) >= Float::from_double(HALF_GAIN))
  assert_true(settled_block.every(sample => sample == 1.0))
}

///|
test "compiled graph topology edit insert delete roundtrip restores rebuilt mono graphs" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_FEEDBACK_SAMPLE_RATE),
    block_size=GRAPH_FEEDBACK_BLOCK_SIZE,
  )
  let topology = @moondsp.DspTopologyController::from_document(
    @moondsp.GraphDocument::of([
      ("constant", @moondsp.DspNode::constant(1.0)),
      ("out", @moondsp.DspNode::output("constant")),
    ]),
    bindings_of([]),
    context,
    crossfade_samples=8,
  )
  let insert_first_block = @moondsp.AudioBuffer::filled(
    GRAPH_FEEDBACK_BLOCK_SIZE,
  )
  let insert_second_block = @moondsp.AudioBuffer::filled(
    GRAPH_FEEDBACK_BLOCK_SIZE,
  )
  let inserted_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let delete_first_block = @moondsp.AudioBuffer::filled(
    GRAPH_FEEDBACK_BLOCK_SIZE,
  )
  let delete_second_block = @moondsp.AudioBuffer::filled(
    GRAPH_FEEDBACK_BLOCK_SIZE,
  )
  let restored_block = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)

  assert_true(
    try
      topology.queue_topology_edits([
        @moondsp.GraphTopologyEdit::Insert(
          "gain",
          @moondsp.DspNode::gain("constant", HALF_GAIN),
        ),
        @moondsp.GraphTopologyEdit::Replace(
          "out",
          @moondsp.DspNode::output("gain"),
        ),
      ])
    catch {
      _ => false
    } noraise {
      _ => true
    },
  )
  topology.process(context)
  keep_block(topology.left(), insert_first_block)
  topology.process(context)
  keep_block(topology.left(), insert_second_block)
  topology.process(context)
  keep_block(topology.left(), inserted_block)

  assert_true(
    try
      topology.queue_topology_edit(@moondsp.GraphTopologyEdit::Delete("gain"))
    catch {
      _ => false
    } noraise {
      _ => true
    },
  )
  topology.process(context)
  keep_block(topology.left(), delete_first_block)
  topology.process(context)
  keep_block(topology.left(), delete_second_block)
  topology.process(context)
  keep_block(topology.left(), restored_block)

  assert_true(integration_buffer_is_finite_and_bounded(insert_first_block, 1.2))
  assert_true(
    integration_buffer_is_finite_and_bounded(insert_second_block, 1.2),
  )
  assert_true(
    integration_buffer_is_finite_and_bounded(inserted_block, HALF_GAIN),
  )
  assert_true(integration_buffer_is_finite_and_bounded(delete_first_block, 1.2))
  assert_true(
    integration_buffer_is_finite_and_bounded(delete_second_block, 1.2),
  )
  assert_true(integration_buffer_is_finite_and_bounded(restored_block, 1.0))
  assert_true(insert_first_block.get(0) == 1.0)
  assert_true(
    inserted_block.every(sample => sample == Float::from_double(HALF_GAIN)),
  )
  assert_true(delete_first_block.get(0) == Float::from_double(HALF_GAIN))
  assert_true(restored_block.every(sample => sample == 1.0))
}

///|
test "compiled stereo graph hot swap preserves bounded stereo output" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_FEEDBACK_SAMPLE_RATE),
    block_size=GRAPH_FEEDBACK_BLOCK_SIZE,
  )
  let active = @moondsp.Dsp::compile(
    keyed(
      @moondsp.AnalyzedGraph::analyze(
        @moondsp.GraphDocument::of([
          ("constant", @moondsp.DspNode::constant(0.25)),
          ("pan", @moondsp.DspNode::pan("constant", GRAPH_STEREO_CENTER)),
          ("out", @moondsp.DspNode::output("pan")),
        ]),
      ),
      [],
    ),
    context,
  )
  let replacement = @moondsp.Dsp::compile(
    keyed(
      @moondsp.AnalyzedGraph::analyze(
        @moondsp.GraphDocument::of([
          ("constant", @moondsp.DspNode::constant(0.75)),
          ("pan", @moondsp.DspNode::pan("constant", GRAPH_STEREO_CENTER)),
          ("out", @moondsp.DspNode::output("pan")),
        ]),
      ),
      [],
    ),
    context,
  )
  let hot_swap = @moondsp.DspHotSwap::from_graph(active, crossfade_samples=8)
  let first_left = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let first_right = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_left = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_right = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let settled_left = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let settled_right = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)

  assert_true(
    try hot_swap.queue_swap(replacement) catch {
      _ => false
    } noraise {
      _ => true
    },
  )
  hot_swap.process(context)
  keep_block(hot_swap.left(), first_left)
  keep_block(hot_swap.right(), first_right)
  hot_swap.process(context)
  keep_block(hot_swap.left(), second_left)
  keep_block(hot_swap.right(), second_right)
  hot_swap.process(context)
  keep_block(hot_swap.left(), settled_left)
  keep_block(hot_swap.right(), settled_right)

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
    second_left.every(sample => {
      (sample - 0.75 * Float::from_double(GRAPH_STEREO_CENTER_GAIN)).abs() <
      Float::from_double(INTEGRATION_BUFFER_EPSILON)
    }),
  )
  assert_true(
    settled_left.every(sample => {
      (sample - 0.75 * Float::from_double(GRAPH_STEREO_CENTER_GAIN)).abs() <
      Float::from_double(INTEGRATION_BUFFER_EPSILON)
    }),
  )
}

///|
test "compiled stereo graph topology edit crossfades rebuilt stereo graphs" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_FEEDBACK_SAMPLE_RATE),
    block_size=GRAPH_FEEDBACK_BLOCK_SIZE,
  )
  let topology = @moondsp.DspTopologyController::from_document(
    @moondsp.GraphDocument::of([
      ("constant", @moondsp.DspNode::constant(1.0)),
      ("pan", @moondsp.DspNode::pan("constant", GRAPH_STEREO_CENTER)),
      ("out", @moondsp.DspNode::output("pan")),
    ]),
    bindings_of([Param("pan", Position)]),
    context,
    crossfade_samples=8,
  )
  let first_left = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let first_right = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_left = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let second_right = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let settled_left = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)
  let settled_right = @moondsp.AudioBuffer::filled(GRAPH_FEEDBACK_BLOCK_SIZE)

  assert_true(
    try
      topology.queue_topology_edit(
        @moondsp.GraphTopologyEdit::Replace(
          "pan",
          @moondsp.DspNode::pan("constant", GRAPH_STEREO_HARD_RIGHT),
        ),
      )
    catch {
      _ => false
    } noraise {
      _ => true
    },
  )
  assert_true(
    topology.set_all(
      staged(key => topology.slot(key), [
        (Param("pan", Position), GRAPH_STEREO_HARD_LEFT),
      ]),
    )
    is None,
  )
  topology.process(context)
  keep_block(topology.left(), first_left)
  keep_block(topology.right(), first_right)
  topology.process(context)
  keep_block(topology.left(), second_left)
  keep_block(topology.right(), second_right)
  topology.process(context)
  keep_block(topology.left(), settled_left)
  keep_block(topology.right(), settled_right)

  assert_true(integration_buffer_is_finite_and_bounded(first_left, 1.5))
  assert_true(integration_buffer_is_finite_and_bounded(second_left, 1.5))
  assert_true(integration_buffer_is_finite_and_bounded(settled_left, 1.0))
  assert_true(integration_buffer_is_finite_and_bounded(first_right, 1.0))
  assert_true(integration_buffer_is_finite_and_bounded(second_right, 1.0))
  assert_true(integration_buffer_is_finite_and_bounded(settled_right, 0.0))
  assert_true(first_left.get(0) == 1.0)
  assert_true(second_left.get(0) >= 1.0)
  assert_true(
    first_right.every(sample => {
      sample.abs() < Float::from_double(INTEGRATION_BUFFER_EPSILON)
    }),
  )
  assert_true(
    second_right.every(sample => {
      sample.abs() < Float::from_double(INTEGRATION_BUFFER_EPSILON)
    }),
  )
  assert_true(settled_left.every(sample => sample == 1.0))
  assert_true(
    settled_right.every(sample => {
      sample.abs() < Float::from_double(INTEGRATION_BUFFER_EPSILON)
    }),
  )
}

///|
test "compiled graph voice path stays coherent across gates and runtime updates" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(GRAPH_VOICE_SAMPLE_RATE),
    block_size=GRAPH_VOICE_BLOCK_SIZE,
  )
  let nodes = @moondsp.GraphDocument::of([
    ("out", @moondsp.DspNode::output("clip")),
    ("clip", @moondsp.DspNode::clip("delay", GRAPH_VOICE_CLIP)),
    (
      "delay",
      @moondsp.DspNode::delay(
        input="gain",
        max_delay=GRAPH_VOICE_MAX_DELAY,
        delay=GRAPH_VOICE_DELAY,
      ),
    ),
    ("gain", @moondsp.DspNode::gain("filter", GRAPH_VOICE_GAIN)),
    (
      "filter",
      @moondsp.DspNode::biquad(
        input="product",
        mode=@moondsp.BiquadMode::LowPass,
        cutoff_hz=GRAPH_VOICE_CUTOFF,
        q=GRAPH_VOICE_Q,
      ),
    ),
    ("product", @moondsp.DspNode::mul("osc", "env")),
    (
      "env",
      @moondsp.DspNode::adsr(
        attack=0.0,
        decay=0.0,
        sustain=GRAPH_VOICE_SUSTAIN,
        release=GRAPH_VOICE_RELEASE,
      ),
    ),
    (
      "osc",
      @moondsp.DspNode::oscillator(@moondsp.Waveform::Square, GRAPH_VOICE_FREQ),
    ),
  ])
  let compiled = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(nodes), [
      Gate("env"),
      Param("gain", Amount),
      Param("delay", DelayTime),
    ]),
    context,
  )
  let output = @moondsp.AudioBuffer::filled(GRAPH_VOICE_BLOCK_SIZE)

  assert_true(
    compiled.set_all(staged(key => compiled.slot(key), [(Gate("env"), 1.0)]))
    is None,
  )
  compiled.process(context)
  keep_block(compiled.left(), output)

  assert_true(
    integration_buffer_is_finite_and_bounded(output, GRAPH_VOICE_CLIP),
  )
  assert_true(integration_any_non_zero(output))

  assert_true(
    compiled.set_all(
      staged(key => compiled.slot(key), [(Param("gain", Amount), 0.0)]),
    )
    is None,
  )
  compiled.process(context)
  keep_block(compiled.left(), output)

  assert_true(
    integration_buffer_is_finite_and_bounded(output, GRAPH_VOICE_CLIP),
  )
  assert_true(integration_any_non_zero(output))
  assert_true(integration_all_zero_from(output, GRAPH_VOICE_DELAY_SAMPLES))

  assert_true(
    compiled.set_all(
      staged(key => compiled.slot(key), [
        (Param("gain", Amount), GRAPH_VOICE_GAIN),
      ]),
    )
    is None,
  )
  assert_true(
    compiled.set_all(
      staged(key => compiled.slot(key), [
        (Param("delay", DelayTime), GRAPH_VOICE_DELAY),
      ]),
    )
    is None,
  )
  compiled.process(context)
  keep_block(compiled.left(), output)

  assert_true(
    integration_buffer_is_finite_and_bounded(output, GRAPH_VOICE_CLIP),
  )
  assert_true(integration_any_non_zero(output))

  assert_true(
    compiled.set_all(staged(key => compiled.slot(key), [(Gate("env"), 0.0)]))
    is None,
  )
  compiled.process(context)
  keep_block(compiled.left(), output)

  assert_true(
    integration_buffer_is_finite_and_bounded(output, GRAPH_VOICE_CLIP),
  )

  for repeat = 0; repeat < 6; repeat = repeat + 1 {
    compiled.process(context)
    keep_block(compiled.left(), output)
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
  let nodes = @moondsp.GraphDocument::of([
    ("out", @moondsp.DspNode::output("clip")),
    ("clip", @moondsp.DspNode::clip("delay", GRAPH_VOICE_CLIP)),
    (
      "delay",
      @moondsp.DspNode::delay(
        input="gain",
        max_delay=GRAPH_VOICE_MAX_DELAY,
        delay=GRAPH_VOICE_DELAY,
      ),
    ),
    ("gain", @moondsp.DspNode::gain("filter", GRAPH_VOICE_GAIN)),
    (
      "filter",
      @moondsp.DspNode::biquad(
        input="product",
        mode=@moondsp.BiquadMode::LowPass,
        cutoff_hz=GRAPH_VOICE_CUTOFF,
        q=GRAPH_VOICE_Q,
      ),
    ),
    ("product", @moondsp.DspNode::mul("osc", "env")),
    (
      "env",
      @moondsp.DspNode::adsr(
        attack=0.0,
        decay=0.0,
        sustain=GRAPH_VOICE_SUSTAIN,
        release=GRAPH_VOICE_RELEASE,
      ),
    ),
    (
      "osc",
      @moondsp.DspNode::oscillator(@moondsp.Waveform::Square, GRAPH_VOICE_FREQ),
    ),
  ])
  let compiled = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(nodes), [
      Gate("env"),
      Param("gain", Amount),
      Param("delay", DelayTime),
    ]),
    context,
  )
  let output = @moondsp.AudioBuffer::filled(GRAPH_VOICE_BLOCK_SIZE)

  assert_true(
    compiled.set_all(
      staged(key => compiled.slot(key), [
        (Gate("env"), 1.0),
        (Param("gain", Amount), 0.0),
      ]),
    )
    is None,
  )
  compiled.process(context)
  keep_block(compiled.left(), output)

  assert_true(
    integration_buffer_is_finite_and_bounded(output, GRAPH_VOICE_CLIP),
  )
  assert_true(output.every(sample => sample == 0.0))

  assert_true(
    compiled.set_all(
      staged(key => compiled.slot(key), [
        (Param("gain", Amount), GRAPH_VOICE_GAIN),
        (Param("delay", DelayTime), 0.0),
      ]),
    )
    is None,
  )
  compiled.process(context)
  keep_block(compiled.left(), output)

  assert_true(
    integration_buffer_is_finite_and_bounded(output, GRAPH_VOICE_CLIP),
  )
  assert_true(integration_any_non_zero(output))

  assert_true(
    compiled.set_all(staged(key => compiled.slot(key), [(Gate("env"), 0.0)]))
    is None,
  )
  compiled.process(context)
  keep_block(compiled.left(), output)

  assert_true(
    integration_buffer_is_finite_and_bounded(output, GRAPH_VOICE_CLIP),
  )
  assert_true(integration_any_non_zero(output))

  for repeat = 0; repeat < 6; repeat = repeat + 1 {
    compiled.process(context)
    keep_block(compiled.left(), output)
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
  let nodes = @moondsp.GraphDocument::of([
    (
      "osc",
      @moondsp.DspNode::oscillator(
        @moondsp.Waveform::Triangle,
        GRAPH_MULTI_SOURCE_OSC_FREQ,
      ),
    ),
    ("noise", @moondsp.DspNode::noise(GRAPH_MULTI_SOURCE_NOISE_SEED)),
    (
      "noise_gain",
      @moondsp.DspNode::gain("noise", GRAPH_MULTI_SOURCE_NOISE_GAIN),
    ),
    ("mix", @moondsp.DspNode::mix("osc", "noise_gain")),
    (
      "filter",
      @moondsp.DspNode::biquad(
        input="mix",
        mode=@moondsp.BiquadMode::LowPass,
        cutoff_hz=GRAPH_MULTI_SOURCE_CUTOFF,
        q=GRAPH_MULTI_SOURCE_Q,
      ),
    ),
    ("gain", @moondsp.DspNode::gain("filter", GRAPH_MULTI_SOURCE_OUTPUT_GAIN)),
    ("clip", @moondsp.DspNode::clip("gain", GRAPH_MULTI_SOURCE_CLIP)),
    ("out", @moondsp.DspNode::output("clip")),
  ])
  let baseline = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(nodes), [Param("filter", Cutoff)]),
    context,
  )
  let retuned = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(nodes), [Param("filter", Cutoff)]),
    context,
  )
  let baseline_output = @moondsp.AudioBuffer::filled(
    GRAPH_MULTI_SOURCE_BLOCK_SIZE,
  )
  let retuned_output = @moondsp.AudioBuffer::filled(
    GRAPH_MULTI_SOURCE_BLOCK_SIZE,
  )

  baseline.process(context)

  keep_block(baseline.left(), baseline_output)
  retuned.process(context)
  keep_block(retuned.left(), retuned_output)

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
    retuned.set_all(
      staged(key => retuned.slot(key), [
        (Param("filter", Cutoff), GRAPH_MULTI_SOURCE_RETUNED_CUTOFF),
      ]),
    )
    is None,
  )

  baseline.process(context)

  keep_block(baseline.left(), baseline_output)
  retuned.process(context)
  keep_block(retuned.left(), retuned_output)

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
  let nodes = @moondsp.GraphDocument::of([
    (
      "osc",
      @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, GRAPH_HIGHPASS_FREQ),
    ),
    (
      "filter",
      @moondsp.DspNode::biquad(
        input="osc",
        mode=@moondsp.BiquadMode::HighPass,
        cutoff_hz=GRAPH_HIGHPASS_INITIAL_CUTOFF,
        q=GRAPH_HIGHPASS_Q,
      ),
    ),
    ("clip", @moondsp.DspNode::clip("filter", GRAPH_HIGHPASS_CLIP)),
    ("out", @moondsp.DspNode::output("clip")),
  ])
  let baseline = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(nodes), [Param("filter", Cutoff)]),
    context,
  )
  let retuned = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(nodes), [Param("filter", Cutoff)]),
    context,
  )
  let baseline_output = @moondsp.AudioBuffer::filled(GRAPH_HIGHPASS_BLOCK_SIZE)
  let retuned_output = @moondsp.AudioBuffer::filled(GRAPH_HIGHPASS_BLOCK_SIZE)

  baseline.process(context)

  keep_block(baseline.left(), baseline_output)
  retuned.process(context)
  keep_block(retuned.left(), retuned_output)

  assert_true(
    retuned.set_all(
      staged(key => retuned.slot(key), [
        (Param("filter", Cutoff), GRAPH_HIGHPASS_RETUNED_CUTOFF),
      ]),
    )
    is None,
  )

  baseline.process(context)

  keep_block(baseline.left(), baseline_output)
  retuned.process(context)
  keep_block(retuned.left(), retuned_output)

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
  let nodes = @moondsp.GraphDocument::of([
    (
      "osc",
      @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, GRAPH_BANDPASS_FREQ),
    ),
    (
      "filter",
      @moondsp.DspNode::biquad(
        input="osc",
        mode=@moondsp.BiquadMode::BandPass,
        cutoff_hz=GRAPH_BANDPASS_INITIAL_CUTOFF,
        q=GRAPH_BANDPASS_Q,
      ),
    ),
    ("clip", @moondsp.DspNode::clip("filter", GRAPH_BANDPASS_CLIP)),
    ("out", @moondsp.DspNode::output("clip")),
  ])
  let baseline = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(nodes), [Param("filter", Cutoff)]),
    context,
  )
  let retuned = @moondsp.Dsp::compile(
    keyed(@moondsp.AnalyzedGraph::analyze(nodes), [Param("filter", Cutoff)]),
    context,
  )
  let baseline_output = @moondsp.AudioBuffer::filled(GRAPH_BANDPASS_BLOCK_SIZE)
  let retuned_output = @moondsp.AudioBuffer::filled(GRAPH_BANDPASS_BLOCK_SIZE)

  baseline.process(context)

  keep_block(baseline.left(), baseline_output)
  retuned.process(context)
  keep_block(retuned.left(), retuned_output)

  assert_true(
    retuned.set_all(
      staged(key => retuned.slot(key), [
        (Param("filter", Cutoff), GRAPH_BANDPASS_RETUNED_CUTOFF),
      ]),
    )
    is None,
  )

  baseline.process(context)

  keep_block(baseline.left(), baseline_output)
  retuned.process(context)
  keep_block(retuned.left(), retuned_output)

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
  let graph : @moondsp.GraphBuilder = @moondsp.GraphBuilder::output(
    @moondsp.GraphBuilder::gain(
      @moondsp.GraphBuilder::biquad(
        @moondsp.GraphBuilder::oscillator(
          @moondsp.range(
            @moondsp.GraphBuilder::oscillator(
              @moondsp.GraphBuilder::constant(2.0),
              @moondsp.Waveform::Sine,
            ),
            200.0,
            400.0,
          ),
          @moondsp.Waveform::Sine,
        ),
        @moondsp.BiquadMode::LowPass,
        800.0,
        1.0,
      ),
      0.3,
    ),
  )
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let compiled = @moondsp.Dsp::compile(keyed(graph.analyze(), []), ctx)
  let buf = @moondsp.AudioBuffer::filled(128)
  compiled.process(ctx)
  keep_block(compiled.left(), buf)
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
  buffer.every(sample => {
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
  rendered : @moondsp.BufferView,
  block : @moondsp.AudioBuffer,
) -> Unit {
  for i in 0..<block.length() {
    block.set(i, rendered.get(i))
  }
}
