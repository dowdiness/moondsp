// Test-only diagnostic harness for browser crackle investigation (#211/#212).
// These exports live in browser_test.wasm for Playwright and are not loaded by
// production browser playback.

///|
const CRACKLE_PROBE_METRIC_COUNT : Int32 = 14

///|
const CRACKLE_PROBE_METRIC_PEAK_ABS : Int32 = 0

///|
const CRACKLE_PROBE_METRIC_RMS : Int32 = 1

///|
const CRACKLE_PROBE_METRIC_MEAN : Int32 = 2

///|
const CRACKLE_PROBE_METRIC_NON_FINITE_COUNT : Int32 = 3

///|
const CRACKLE_PROBE_METRIC_SANITIZED_COUNT : Int32 = 4

///|
const CRACKLE_PROBE_METRIC_MAX_STEP_ABS : Int32 = 5

///|
const CRACKLE_PROBE_METRIC_BOUNDARY_STEP_ABS : Int32 = 6

///|
const CRACKLE_PROBE_METRIC_MAX_RESIDUAL_ABS : Int32 = 7

///|
const CRACKLE_PROBE_METRIC_RMS_RESIDUAL : Int32 = 8

///|
const CRACKLE_PROBE_METRIC_FIRST_SAMPLE : Int32 = 9

///|
const CRACKLE_PROBE_METRIC_LAST_SAMPLE : Int32 = 10

///|
const CRACKLE_PROBE_METRIC_BOUNDARY_STEP_DELTA : Int32 = 11

///|
const CRACKLE_PROBE_METRIC_MAX_STEP_INDEX : Int32 = 12

///|
const CRACKLE_PROBE_METRIC_MAX_RESIDUAL_INDEX : Int32 = 13

///|
const CRACKLE_PROBE_MAX_BLOCK_SIZE : Int32 = 4096

///|
const CRACKLE_PROBE_MAX_BLOCK_COUNT : Int32 = 4096

///|
const CRACKLE_PROBE_MAX_TOTAL_SAMPLES : Int32 = 1048576

///|
const CRACKLE_PROBE_ERROR_OK : Int32 = 0

///|
const CRACKLE_PROBE_ERROR_INVALID_ROUTE : Int32 = 1

///|
const CRACKLE_PROBE_ERROR_INVALID_WAVEFORM : Int32 = 2

///|
const CRACKLE_PROBE_ERROR_INVALID_FREQ : Int32 = 3

///|
const CRACKLE_PROBE_ERROR_INVALID_SAMPLE_RATE : Int32 = 4

///|
const CRACKLE_PROBE_ERROR_INVALID_BLOCK_SIZE : Int32 = 5

///|
const CRACKLE_PROBE_ERROR_INVALID_BLOCK_COUNT : Int32 = 6

///|
const CRACKLE_PROBE_ERROR_COMPILE_FAILED : Int32 = 7

///|
const CRACKLE_PROBE_ERROR_CONTROL_FAILED : Int32 = 8

///|
const CRACKLE_PROBE_ERROR_NOTE_ON_FAILED : Int32 = 9

///|
const CRACKLE_PROBE_ERROR_STREAM_NOT_INITIALIZED : Int32 = 10

///|
priv enum CrackleProbeStreamState {
  StreamDirect(
    Int32,
    @moondsp.Waveform,
    @moondsp.PhaseStep,
    @moondsp.Oscillator,
    @moondsp.Oscillator,
  )
  StreamCompiled(
    @moondsp.Waveform,
    @moondsp.PhaseStep,
    @moondsp.AudioPatch[Unit],
    @moondsp.Oscillator,
  )
  StreamVoicePool(
    @moondsp.Waveform,
    @moondsp.PhaseStep,
    @moondsp.VoicePool,
    @moondsp.AudioBuffer,
    @moondsp.Oscillator,
    Float,
  )
  StreamBrowserSynthShape(@moondsp.VoicePool, @moondsp.AudioBuffer)
}

///|
/// The probe's inputs, parsed: the frequency's phase step and the context
/// are built here, so the routes need no checks.
priv struct CrackleProbeValidatedInput {
  route_id : Int32
  waveform : @moondsp.Waveform
  freq_hz : Double
  step : @moondsp.PhaseStep
  context : @moondsp.DspContext
  block_size : Int32
}

///|
let crackle_probe_metrics : @ref.Ref[FixedArray[Double]?] = Ref(None)

///|
let crackle_probe_output : @ref.Ref[@moondsp.AudioBuffer?] = Ref(None)

///|
let crackle_probe_reference : @ref.Ref[@moondsp.AudioBuffer?] = Ref(None)

///|
let crackle_probe_residual : @ref.Ref[@moondsp.AudioBuffer?] = Ref(None)

///|
let crackle_probe_blocks : @ref.Ref[Int32] = Ref(0)

///|
let crackle_probe_last_error_code : @ref.Ref[Int32] = Ref(0)

///|
let crackle_probe_stream_state : @ref.Ref[CrackleProbeStreamState?] = Ref(None)

///|
let crackle_probe_stream_context : @ref.Ref[@moondsp.DspContext?] = Ref(None)

///|
let crackle_probe_stream_block_size : @ref.Ref[Int32] = Ref(0)

///|
let crackle_probe_stream_has_previous : @ref.Ref[Bool] = Ref(false)

///|
let crackle_probe_stream_previous_output : @ref.Ref[Double] = Ref(0.0)

///|
let crackle_probe_stream_previous_reference : @ref.Ref[Double] = Ref(0.0)

///|
#export_name("crackle_probe_reset")
pub fn crackle_probe_reset() -> Unit {
  crackle_probe_clear_results()
  crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_OK
}

///|
/// Run a Phase-1 crackle probe. Route ids:
/// 0 = direct tick_waveform loop; 1 = direct process_waveform;
/// 2 = Dsp oscillator(waveform, freq);
/// 3 = Dsp oscillator(waveform, placeholder) + Frequency control;
/// 4 = Dsp oscillator_from(constant(freq), waveform);
/// 5 = Dsp oscillator_from(controlled constant, waveform);
/// 6 = VoicePool note_on(Map([(Note, freq)])) binding to Frequency;
/// 7 = VoicePool browser-synth-shape clone with selectable waveform.
/// Waveform ids: 0=Sine, 1=Saw, 2=Square, 3=Triangle.
/// Route 7 has no direct oscillator reference; residual metrics are disabled
/// by copying its output into the reference buffer before metric collection.
#export_name("crackle_probe_run")
pub fn crackle_probe_run(
  route_id : Int32,
  waveform_id : Int32,
  freq_hz : Double,
  sample_rate : Double,
  block_size : Int32,
  block_count : Int32,
) -> Bool {
  crackle_probe_clear_results()
  crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_OK
  let input = match
    crackle_probe_validate_inputs(
      route_id,
      waveform_id,
      freq_hz,
      sample_rate,
      block_size,
      block_count~,
    ) {
    Some(value) => value
    None => return false
  }

  let context = input.context
  let output = @moondsp.AudioBuffer::filled(input.block_size)
  let reference = @moondsp.AudioBuffer::filled(input.block_size)
  let residual = @moondsp.AudioBuffer::filled(input.block_size)
  let metrics = FixedArray::make(block_count * CRACKLE_PROBE_METRIC_COUNT, 0.0)
  let ok = if input.route_id == 0 || input.route_id == 1 {
    crackle_probe_run_direct(
      input.route_id,
      input.waveform,
      input.step,
      context,
      input.block_size,
      block_count,
      output,
      reference,
      residual,
      metrics,
    )
  } else if input.route_id <= 5 {
    crackle_probe_run_compiled(
      input.route_id,
      input.waveform,
      input.freq_hz,
      input.step,
      context,
      input.block_size,
      block_count,
      output,
      reference,
      residual,
      metrics,
    )
  } else if input.route_id == 6 {
    crackle_probe_run_voice_pool(
      input.waveform,
      input.freq_hz,
      input.step,
      context,
      input.block_size,
      block_count,
      output,
      reference,
      residual,
      metrics,
    )
  } else {
    crackle_probe_run_browser_synth_shape(
      input.waveform,
      input.freq_hz,
      context,
      input.block_size,
      block_count,
      output,
      reference,
      residual,
      metrics,
    )
  }
  if ok {
    crackle_probe_metrics.val = Some(metrics)
    crackle_probe_output.val = Some(output)
    crackle_probe_reference.val = Some(reference)
    crackle_probe_residual.val = Some(residual)
    crackle_probe_blocks.val = block_count
    crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_OK
  }
  ok
}

///|
/// Initialize a streaming crackle probe. Each subsequent
/// `crackle_probe_stream_process` call advances exactly one render quantum and
/// appends one block of metrics readable through `crackle_probe_metric`.
#export_name("crackle_probe_stream_init")
pub fn crackle_probe_stream_init(
  route_id : Int32,
  waveform_id : Int32,
  freq_hz : Double,
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  crackle_probe_clear_results()
  crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_OK
  let input = match
    crackle_probe_validate_inputs(
      route_id, waveform_id, freq_hz, sample_rate, block_size,
    ) {
    Some(value) => value
    None => return false
  }

  let context = input.context
  let output = @moondsp.AudioBuffer::filled(input.block_size)
  let state = if input.route_id == 0 || input.route_id == 1 {
    Some(
      StreamDirect(
        input.route_id,
        input.waveform,
        input.step,
        @moondsp.Oscillator(),
        @moondsp.Oscillator(),
      ),
    )
  } else if input.route_id <= 5 {
    crackle_probe_stream_compiled_state(
      input.route_id,
      input.waveform,
      input.freq_hz,
      input.step,
      context,
    )
  } else if input.route_id == 6 {
    crackle_probe_stream_voice_pool_state(
      input.waveform,
      input.freq_hz,
      input.step,
      context,
      input.block_size,
    )
  } else {
    crackle_probe_stream_browser_synth_shape_state(
      input.waveform,
      input.freq_hz,
      context,
      input.block_size,
    )
  }

  match state {
    Some(stream_state) => {
      crackle_probe_stream_state.val = Some(stream_state)
      crackle_probe_stream_context.val = Some(context)
      crackle_probe_stream_block_size.val = input.block_size
      crackle_probe_stream_has_previous.val = false
      crackle_probe_stream_previous_output.val = 0.0
      crackle_probe_stream_previous_reference.val = 0.0
      crackle_probe_metrics.val = Some(
        FixedArray::make(
          CRACKLE_PROBE_MAX_BLOCK_COUNT * CRACKLE_PROBE_METRIC_COUNT,
          0.0,
        ),
      )
      crackle_probe_output.val = Some(output)
      crackle_probe_reference.val = Some(
        @moondsp.AudioBuffer::filled(input.block_size),
      )
      crackle_probe_residual.val = Some(
        @moondsp.AudioBuffer::filled(input.block_size),
      )
      crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_OK
      true
    }
    None => false
  }
}

///|
/// Process one streaming render quantum initialized by
/// `crackle_probe_stream_init`.
#export_name("crackle_probe_stream_process")
pub fn crackle_probe_stream_process() -> Bool {
  match crackle_probe_stream_state.val {
    Some(stream_state) =>
      match
        (
          crackle_probe_stream_context.val,
          crackle_probe_output.val,
          crackle_probe_reference.val,
          crackle_probe_residual.val,
          crackle_probe_metrics.val,
        ) {
        (
          Some(context),
          Some(output),
          Some(reference),
          Some(residual),
          Some(metrics),
        ) => {
          let block_index = crackle_probe_blocks.val
          if block_index < 0 || block_index >= CRACKLE_PROBE_MAX_BLOCK_COUNT {
            crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_INVALID_BLOCK_COUNT
            return false
          }
          let block_size = crackle_probe_stream_block_size.val
          let sanitized_count = match stream_state {
            StreamDirect(route_id, waveform, step, output_osc, reference_osc) => {
              if route_id == 0 {
                for i in 0..<block_size {
                  output.set(i, output_osc.tick_waveform(waveform~, step~))
                }
              } else {
                output_osc.process_waveform(context~, output~, waveform~, step~)
              }
              reference_osc.process_waveform(
                context~,
                output=reference,
                waveform~,
                step~,
              )
              0
            }
            StreamCompiled(waveform, step, graph, reference_osc) => {
              graph.process(context)
              crackle_probe_copy_buffer(graph.left(), output, block_size)
              reference_osc.process_waveform(
                context~,
                output=reference,
                waveform~,
                step~,
              )
              graph.last_sanitized_count()
            }
            StreamVoicePool(
              waveform,
              step,
              pool,
              right,
              reference_osc,
              left_gain,
            ) => {
              output.fill(0.0)
              right.fill(0.0)
              pool.process(
                context,
                output=try! @moondsp.StereoBuffer(left=output, right~),
              )
              reference_osc.process_waveform(
                context~,
                output=reference,
                waveform~,
                step~,
              )
              crackle_probe_scale_buffer(reference, block_size, left_gain)
              pool.last_sanitized_count()
            }
            StreamBrowserSynthShape(pool, right) => {
              output.fill(0.0)
              right.fill(0.0)
              pool.process(
                context,
                output=try! @moondsp.StereoBuffer(left=output, right~),
              )
              crackle_probe_copy_buffer(output.view(), reference, block_size)
              pool.last_sanitized_count()
            }
          }
          crackle_probe_write_metrics(
            metrics,
            block_index,
            output,
            reference,
            residual,
            block_size,
            sanitized_count,
            crackle_probe_stream_has_previous.val,
            crackle_probe_stream_previous_output.val,
            crackle_probe_stream_previous_reference.val,
          )
          crackle_probe_stream_previous_output.val = output
            .get(block_size - 1)
            .to_double()
          crackle_probe_stream_previous_reference.val = reference
            .get(block_size - 1)
            .to_double()
          crackle_probe_stream_has_previous.val = true
          crackle_probe_blocks.val = block_index + 1
          crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_OK
          true
        }
        _ => {
          crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_STREAM_NOT_INITIALIZED
          false
        }
      }
    None => {
      crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_STREAM_NOT_INITIALIZED
      false
    }
  }
}

///|
/// Read one per-block metric. Metric ids:
/// 0 peak_abs; 1 rms; 2 mean; 3 nan_or_inf_count after buffer writes;
/// 4 Dsp sanitized_count; 5 max_step_abs within block;
/// 6 raw block_boundary_step_abs; 7 max_abs_residual_vs_reference;
/// 8 rms_residual_vs_reference; 9 first_sample; 10 last_sample;
/// 11 absolute boundary-step difference vs reference; 12 max_step_index;
/// 13 max_residual_index.
#export_name("crackle_probe_metric")
pub fn crackle_probe_metric(block_index : Int32, metric_id : Int32) -> Double {
  match crackle_probe_metrics.val {
    Some(metrics) =>
      if block_index >= 0 &&
        block_index < crackle_probe_blocks.val &&
        metric_id >= 0 &&
        metric_id < CRACKLE_PROBE_METRIC_COUNT {
        metrics[block_index * CRACKLE_PROBE_METRIC_COUNT + metric_id]
      } else {
        0.0
      }
    None => 0.0
  }
}

///|
/// Read a sample from the last processed block: 0=output, 1=reference,
/// 2=residual. Per-block metrics remain available through `crackle_probe_metric`.
#export_name("crackle_probe_sample")
pub fn crackle_probe_sample(kind_id : Int32, sample_index : Int32) -> Double {
  let maybe_buffer = match kind_id {
    0 => crackle_probe_output.val
    1 => crackle_probe_reference.val
    2 => crackle_probe_residual.val
    _ => None
  }
  match maybe_buffer {
    Some(buffer) =>
      if sample_index >= 0 && sample_index < buffer.length() {
        buffer.get(sample_index).to_double()
      } else {
        0.0
      }
    None => 0.0
  }
}

///|
#export_name("crackle_probe_last_error")
pub fn crackle_probe_last_error() -> Int32 {
  crackle_probe_last_error_code.val
}

///|
#export_name("crackle_probe_block_count")
pub fn crackle_probe_block_count() -> Int32 {
  crackle_probe_blocks.val
}

///|
fn crackle_probe_clear_results() -> Unit {
  crackle_probe_metrics.val = None
  crackle_probe_output.val = None
  crackle_probe_reference.val = None
  crackle_probe_residual.val = None
  crackle_probe_blocks.val = 0
  crackle_probe_stream_state.val = None
  crackle_probe_stream_context.val = None
  crackle_probe_stream_block_size.val = 0
  crackle_probe_stream_has_previous.val = false
  crackle_probe_stream_previous_output.val = 0.0
  crackle_probe_stream_previous_reference.val = 0.0
}

///|
fn crackle_probe_validate_inputs(
  route_id : Int32,
  waveform_id : Int32,
  freq_hz : Double,
  sample_rate : Double,
  block_size : Int32,
  block_count? : Int32,
) -> CrackleProbeValidatedInput? {
  if route_id < 0 || route_id > 7 {
    crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_INVALID_ROUTE
    return None
  }
  let waveform = match crackle_probe_waveform(waveform_id) {
    Some(value) => value
    None => {
      crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_INVALID_WAVEFORM
      return None
    }
  }
  guard freq_hz > 0.0 else {
    crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_INVALID_FREQ
    return None
  }
  let sample_rate = @moondsp.SampleRate(sample_rate) catch {
    _ => {
      crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_INVALID_SAMPLE_RATE
      return None
    }
  }
  let step = @moondsp.PhaseStep(freq_hz, sample_rate) catch {
    _ => {
      crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_INVALID_FREQ
      return None
    }
  }
  if block_size <= 0 || block_size > CRACKLE_PROBE_MAX_BLOCK_SIZE {
    crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_INVALID_BLOCK_SIZE
    return None
  }
  match block_count {
    Some(count) => {
      if count <= 0 || count > CRACKLE_PROBE_MAX_BLOCK_COUNT {
        crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_INVALID_BLOCK_COUNT
        return None
      }
      if count > CRACKLE_PROBE_MAX_TOTAL_SAMPLES / block_size {
        crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_INVALID_BLOCK_COUNT
        return None
      }
    }
    None => ()
  }
  let context = @moondsp.DspContext(sample_rate~, block_size~) catch {
    _ => {
      crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_INVALID_BLOCK_SIZE
      return None
    }
  }
  Some({ route_id, waveform, freq_hz, step, context, block_size, })
}

///|
fn crackle_probe_waveform(id : Int32) -> @moondsp.Waveform? {
  match id {
    0 => Some(@moondsp.Waveform::Sine)
    1 => Some(@moondsp.Waveform::Saw)
    2 => Some(@moondsp.Waveform::Square)
    3 => Some(@moondsp.Waveform::Triangle)
    _ => None
  }
}

///|
fn crackle_probe_run_direct(
  route_id : Int32,
  waveform : @moondsp.Waveform,
  step : @moondsp.PhaseStep,
  context : @moondsp.DspContext,
  block_size : Int32,
  block_count : Int32,
  output : @moondsp.AudioBuffer,
  reference : @moondsp.AudioBuffer,
  residual : @moondsp.AudioBuffer,
  metrics : FixedArray[Double],
) -> Bool {
  let output_osc = @moondsp.Oscillator()
  let reference_osc = @moondsp.Oscillator()
  let mut has_previous = false
  let mut previous_output = 0.0
  let mut previous_reference = 0.0
  for block in 0..<block_count {
    if route_id == 0 {
      for i in 0..<block_size {
        output.set(i, output_osc.tick_waveform(waveform~, step~))
      }
    } else {
      output_osc.process_waveform(context~, output~, waveform~, step~)
    }
    reference_osc.process_waveform(context~, output=reference, waveform~, step~)
    crackle_probe_write_metrics(
      metrics, block, output, reference, residual, block_size, 0, has_previous, previous_output,
      previous_reference,
    )
    previous_output = output.get(block_size - 1).to_double()
    previous_reference = reference.get(block_size - 1).to_double()
    has_previous = true
  }
  true
}

///|
fn crackle_probe_run_compiled(
  route_id : Int32,
  waveform : @moondsp.Waveform,
  freq_hz : Double,
  step : @moondsp.PhaseStep,
  context : @moondsp.DspContext,
  block_size : Int32,
  block_count : Int32,
  output : @moondsp.AudioBuffer,
  reference : @moondsp.AudioBuffer,
  residual : @moondsp.AudioBuffer,
  metrics : FixedArray[Double],
) -> Bool {
  match
    crackle_probe_stream_compiled_state(
      route_id, waveform, freq_hz, step, context,
    ) {
    Some(StreamCompiled(stream_waveform, stream_step, graph, reference_osc)) => {
      let mut has_previous = false
      let mut previous_output = 0.0
      let mut previous_reference = 0.0
      for block in 0..<block_count {
        graph.process(context)
        crackle_probe_copy_buffer(graph.left(), output, block_size)
        reference_osc.process_waveform(
          context~,
          output=reference,
          waveform=stream_waveform,
          step=stream_step,
        )
        crackle_probe_write_metrics(
          metrics,
          block,
          output,
          reference,
          residual,
          block_size,
          graph.last_sanitized_count(),
          has_previous,
          previous_output,
          previous_reference,
        )
        previous_output = output.get(block_size - 1).to_double()
        previous_reference = reference.get(block_size - 1).to_double()
        has_previous = true
      }
      true
    }
    _ => false
  }
}

///|
fn crackle_probe_run_voice_pool(
  waveform : @moondsp.Waveform,
  freq_hz : Double,
  step : @moondsp.PhaseStep,
  context : @moondsp.DspContext,
  block_size : Int32,
  block_count : Int32,
  output : @moondsp.AudioBuffer,
  reference : @moondsp.AudioBuffer,
  residual : @moondsp.AudioBuffer,
  metrics : FixedArray[Double],
) -> Bool {
  match
    crackle_probe_stream_voice_pool_state(
      waveform, freq_hz, step, context, block_size,
    ) {
    Some(
      StreamVoicePool(
        stream_waveform,
        stream_step,
        pool,
        right,
        reference_osc,
        left_gain,
      ),
    ) => {
      let mut has_previous = false
      let mut previous_output = 0.0
      let mut previous_reference = 0.0
      for block in 0..<block_count {
        output.fill(0.0)
        right.fill(0.0)
        pool.process(
          context,
          output=try! @moondsp.StereoBuffer(left=output, right~),
        )
        reference_osc.process_waveform(
          context~,
          output=reference,
          waveform=stream_waveform,
          step=stream_step,
        )
        crackle_probe_scale_buffer(reference, block_size, left_gain)
        crackle_probe_write_metrics(
          metrics,
          block,
          output,
          reference,
          residual,
          block_size,
          pool.last_sanitized_count(),
          has_previous,
          previous_output,
          previous_reference,
        )
        previous_output = output.get(block_size - 1).to_double()
        previous_reference = reference.get(block_size - 1).to_double()
        has_previous = true
      }
      true
    }
    _ => false
  }
}

///|
fn crackle_probe_run_browser_synth_shape(
  waveform : @moondsp.Waveform,
  freq_hz : Double,
  context : @moondsp.DspContext,
  block_size : Int32,
  block_count : Int32,
  output : @moondsp.AudioBuffer,
  reference : @moondsp.AudioBuffer,
  residual : @moondsp.AudioBuffer,
  metrics : FixedArray[Double],
) -> Bool {
  match
    crackle_probe_stream_browser_synth_shape_state(
      waveform, freq_hz, context, block_size,
    ) {
    Some(StreamBrowserSynthShape(pool, right)) => {
      let mut has_previous = false
      let mut previous_output = 0.0
      let mut previous_reference = 0.0
      for block in 0..<block_count {
        output.fill(0.0)
        right.fill(0.0)
        pool.process(
          context,
          output=try! @moondsp.StereoBuffer(left=output, right~),
        )
        crackle_probe_copy_buffer(output.view(), reference, block_size)
        crackle_probe_write_metrics(
          metrics,
          block,
          output,
          reference,
          residual,
          block_size,
          pool.last_sanitized_count(),
          has_previous,
          previous_output,
          previous_reference,
        )
        previous_output = output.get(block_size - 1).to_double()
        previous_reference = reference.get(block_size - 1).to_double()
        has_previous = true
      }
      true
    }
    _ => false
  }
}

///|
fn crackle_probe_stream_compiled_state(
  route_id : Int32,
  waveform : @moondsp.Waveform,
  freq_hz : Double,
  step : @moondsp.PhaseStep,
  context : @moondsp.DspContext,
) -> CrackleProbeStreamState? {
  let document = match route_id {
    2 =>
      try! @moondsp.GraphDocument::of([
        ("osc", @moondsp.DspNode::oscillator(waveform, freq_hz)),
        ("out", @moondsp.DspNode::output("osc")),
      ])
    3 =>
      try! @moondsp.GraphDocument::of([
        ("osc", @moondsp.DspNode::oscillator(waveform, 0.0)),
        ("out", @moondsp.DspNode::output("osc")),
      ])
    4 =>
      try! @moondsp.GraphDocument::of([
        ("frequency", @moondsp.DspNode::constant(freq_hz)),
        ("osc", @moondsp.DspNode::oscillator_from("frequency", waveform)),
        ("out", @moondsp.DspNode::output("osc")),
      ])
    5 =>
      try! @moondsp.GraphDocument::of([
        ("frequency", @moondsp.DspNode::constant(0.0)),
        ("osc", @moondsp.DspNode::oscillator_from("frequency", waveform)),
        ("out", @moondsp.DspNode::output("osc")),
      ])
    _ => return None
  }
  // Routes 3 and 5 set the frequency through the one control they bind.
  let bindings : Array[@moondsp.ControlBinding[Unit]] = match route_id {
    3 => [@moondsp.ControlBinding::graph(key=(), node="osc", param=Frequency)]
    5 => [@moondsp.ControlBinding::graph(key=(), node="frequency", param=Value)]
    _ => []
  }
  let template = @moondsp.BoundTemplate::of(
    @moondsp.AnalyzedGraph::analyze(document),
    bindings,
  ) catch {
    _ => {
      crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_CONTROL_FAILED
      return None
    }
  }
  let graph = @moondsp.AudioPatch::compile(template, context, channels=Mono) catch {
    _ => {
      crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_COMPILE_FAILED
      return None
    }
  }
  if !bindings.is_empty() && !(graph.set((), freq_hz) is Applied) {
    crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_CONTROL_FAILED
    return None
  }
  Some(StreamCompiled(waveform, step, graph, @moondsp.Oscillator()))
}

///|
fn crackle_probe_stream_voice_pool_state(
  waveform : @moondsp.Waveform,
  freq_hz : Double,
  step : @moondsp.PhaseStep,
  context : @moondsp.DspContext,
  block_size : Int32,
) -> CrackleProbeStreamState? {
  let template = @moondsp.AnalyzedGraph::analyze(
    try! @moondsp.GraphDocument::of([
      ("osc", @moondsp.DspNode::oscillator(waveform, 0.0)),
      ("out", @moondsp.DspNode::output("osc")),
    ]),
  )
  let bindings = [
    @moondsp.ControlBinding::graph(
      key=@moondsp.Control::Note,
      node="osc",
      param=@moondsp.GraphParam::Frequency,
    ),
  ]
  let bound = @moondsp.BoundTemplate::of(template, bindings) catch {
    _ => {
      crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_COMPILE_FAILED
      return None
    }
  }
  try @moondsp.VoicePool(bound, context, max_voices=1) catch {
    _ => {
      crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_COMPILE_FAILED
      None
    }
  } noraise {
    pool => {
      let controls : Map[@moondsp.Control, Double] = Map([(Note, freq_hz)])
      let handle = @moondsp.NoteStart()
      if pool.note_on(controls, handle) is Some(_) {
        crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_NOTE_ON_FAILED
        return None
      }
      Some(
        StreamVoicePool(
          waveform,
          step,
          pool,
          @moondsp.AudioBuffer::filled(block_size),
          @moondsp.Oscillator(),
          @moondsp.pan_left_gain(@moondsp.PanPosition::or_abort(0.0)),
        ),
      )
    }
  }
}

///|
fn crackle_probe_stream_browser_synth_shape_state(
  waveform : @moondsp.Waveform,
  freq_hz : Double,
  context : @moondsp.DspContext,
  block_size : Int32,
) -> CrackleProbeStreamState? {
  let template = @moondsp.AnalyzedGraph::analyze(
    try! @moondsp.GraphDocument::of([
      ("osc", @moondsp.DspNode::oscillator(waveform, 0.0)),
      (
        "env",
        @moondsp.DspNode::adsr(
          attack=0.002,
          decay=0.8,
          sustain=0.08,
          release=0.02,
        ),
      ),
      (
        "voice",
        @moondsp.DspNode::envelope_gain(input="osc", envelope="env", amount=0.5),
      ),
      (
        "filter",
        @moondsp.DspNode::biquad(
          input="voice",
          mode=@moondsp.BiquadMode::LowPass,
          cutoff_hz=8000.0,
          q=0.707,
        ),
      ),
      ("out", @moondsp.DspNode::output("filter")),
    ]),
  )
  let bindings = [
    @moondsp.ControlBinding::graph(
      key=@moondsp.Control::Note,
      node="osc",
      param=@moondsp.GraphParam::Frequency,
    ),
    @moondsp.ControlBinding::gate(key=@moondsp.Control::Gate, node="env"),
  ]
  let bound = @moondsp.BoundTemplate::of(template, bindings) catch {
    _ => {
      crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_COMPILE_FAILED
      return None
    }
  }
  try @moondsp.VoicePool(bound, context, max_voices=1) catch {
    _ => {
      crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_COMPILE_FAILED
      None
    }
  } noraise {
    pool => {
      let controls : Map[@moondsp.Control, Double] = Map([(Note, freq_hz)])
      let handle = @moondsp.NoteStart()
      if pool.note_on(controls, handle) is Some(_) {
        crackle_probe_last_error_code.val = CRACKLE_PROBE_ERROR_NOTE_ON_FAILED
        return None
      }
      Some(
        StreamBrowserSynthShape(pool, @moondsp.AudioBuffer::filled(block_size)),
      )
    }
  }
}

///|
fn crackle_probe_copy_buffer(
  source : @moondsp.BufferView,
  target : @moondsp.AudioBuffer,
  block_size : Int32,
) -> Unit {
  for i in 0..<block_size {
    target.set(i, source.get(i))
  }
}

///|
fn crackle_probe_scale_buffer(
  buffer : @moondsp.AudioBuffer,
  block_size : Int32,
  gain : Float,
) -> Unit {
  for i in 0..<block_size {
    buffer.set(i, buffer.get(i) * gain)
  }
}

///|
fn crackle_probe_write_metrics(
  metrics : FixedArray[Double],
  block_index : Int32,
  output : @moondsp.AudioBuffer,
  reference : @moondsp.AudioBuffer,
  residual : @moondsp.AudioBuffer,
  block_size : Int32,
  sanitized_count : Int32,
  has_previous : Bool,
  previous_output : Double,
  previous_reference : Double,
) -> Unit {
  let mut peak_abs = 0.0
  let mut sum = 0.0
  let mut sum_sq = 0.0
  let mut nan_or_inf_count = 0
  let mut max_step_abs = 0.0
  let mut max_step_index = 0
  let mut max_residual_abs = 0.0
  let mut max_residual_index = 0
  let mut residual_sum_sq = 0.0
  for i in 0..<block_size {
    let sample = output.get(i).to_double()
    let reference_sample = reference.get(i).to_double()
    let residual_sample = sample - reference_sample
    residual.set(i, Float::from_double(residual_sample))
    if !@moondsp.is_finite(sample) {
      nan_or_inf_count = nan_or_inf_count + 1
    }
    let abs_sample = sample.abs()
    if abs_sample > peak_abs {
      peak_abs = abs_sample
    }
    sum = sum + sample
    sum_sq = sum_sq + sample * sample
    let abs_residual = residual_sample.abs()
    if abs_residual > max_residual_abs {
      max_residual_abs = abs_residual
      max_residual_index = i
    }
    residual_sum_sq = residual_sum_sq + residual_sample * residual_sample
    if i > 0 {
      let step = (sample - output.get(i - 1).to_double()).abs()
      if step > max_step_abs {
        max_step_abs = step
        max_step_index = i
      }
    }
  }
  let count = block_size.to_double()
  let boundary_step_abs = if has_previous {
    (output.get(0).to_double() - previous_output).abs()
  } else {
    0.0
  }
  let reference_boundary_step_abs = if has_previous {
    (reference.get(0).to_double() - previous_reference).abs()
  } else {
    0.0
  }
  let boundary_step_delta = (boundary_step_abs - reference_boundary_step_abs).abs()
  let base = block_index * CRACKLE_PROBE_METRIC_COUNT
  metrics[base + CRACKLE_PROBE_METRIC_PEAK_ABS] = peak_abs
  metrics[base + CRACKLE_PROBE_METRIC_RMS] = (sum_sq / count).sqrt()
  metrics[base + CRACKLE_PROBE_METRIC_MEAN] = sum / count
  metrics[base + CRACKLE_PROBE_METRIC_NON_FINITE_COUNT] = nan_or_inf_count.to_double()
  metrics[base + CRACKLE_PROBE_METRIC_SANITIZED_COUNT] = sanitized_count.to_double()
  metrics[base + CRACKLE_PROBE_METRIC_MAX_STEP_ABS] = max_step_abs
  metrics[base + CRACKLE_PROBE_METRIC_BOUNDARY_STEP_ABS] = boundary_step_abs
  metrics[base + CRACKLE_PROBE_METRIC_MAX_RESIDUAL_ABS] = max_residual_abs
  metrics[base + CRACKLE_PROBE_METRIC_RMS_RESIDUAL] = (residual_sum_sq / count).sqrt()
  metrics[base + CRACKLE_PROBE_METRIC_FIRST_SAMPLE] = output.get(0).to_double()
  metrics[base + CRACKLE_PROBE_METRIC_LAST_SAMPLE] = output
    .get(block_size - 1)
    .to_double()
  metrics[base + CRACKLE_PROBE_METRIC_BOUNDARY_STEP_DELTA] = boundary_step_delta
  metrics[base + CRACKLE_PROBE_METRIC_MAX_STEP_INDEX] = max_step_index.to_double()
  metrics[base + CRACKLE_PROBE_METRIC_MAX_RESIDUAL_INDEX] = max_residual_index.to_double()
}
