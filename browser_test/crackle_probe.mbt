///|
/// Number of per-block double metrics stored for each processed block.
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
priv suberror CrackleProbeError {
  InvalidRoute
  InvalidWaveform
  InvalidFreq
  InvalidSampleRate
  InvalidBlockSize
  InvalidBlockCount
  CompileFailed
  ControlFailed
  NoteOnFailed
  StreamNotInitialized
}

///|
fn CrackleProbeError::code(self : CrackleProbeError) -> Int32 {
  match self {
    InvalidRoute => 1
    InvalidWaveform => 2
    InvalidFreq => 3
    InvalidSampleRate => 4
    InvalidBlockSize => 5
    InvalidBlockCount => 6
    CompileFailed => 7
    ControlFailed => 8
    NoteOnFailed => 9
    StreamNotInitialized => 10
  }
}

///|
priv enum ProbeRouteKind {
  DirectTick
  DirectFill
  CompiledConstant
  CompiledControlled
  VoicePool
  BrowserSynthShape
}

///|
priv enum CrackleProbeRoute {
  StreamDirect(
    Bool,
    @moondsp.Waveform,
    @moondsp.PhaseStep,
    @moondsp.Oscillator,
    @moondsp.Oscillator,
  )
  StreamCompiled(
    @moondsp.Waveform,
    @moondsp.PhaseStep,
    @moondsp.PatchRuntime[Unit],
    @moondsp.Oscillator,
  )
  StreamVoicePool(
    @moondsp.Waveform,
    @moondsp.PhaseStep,
    @moondsp.VoicePool[@moondsp.Control],
    @moondsp.AudioBuffer,
    @moondsp.Oscillator,
    Float,
  )
  StreamBrowserSynthShape(
    @moondsp.VoicePool[@moondsp.Control],
    @moondsp.AudioBuffer,
  )
}

///|
/// The probe's inputs, parsed once at the boundary: route, waveform, phase step,
/// and DSP context are all validated here so the routes need no re-parsing.
priv struct CrackleProbeValidatedInput {
  route : ProbeRouteKind
  waveform : @moondsp.Waveform
  freq_hz : Double
  step : @moondsp.PhaseStep
  context : @moondsp.DspContext
  block_size : Int32
}

///|
priv struct CrackleProbeResult {
  metrics : FixedArray[Double]
  output : @moondsp.AudioBuffer
  reference : @moondsp.AudioBuffer
  residual : @moondsp.AudioBuffer
  mut blocks : Int32
}

///|
fn CrackleProbeResult::new(
  block_size : Int32,
  capacity_blocks : Int32,
) -> CrackleProbeResult {
  {
    metrics: FixedArray::make(capacity_blocks * CRACKLE_PROBE_METRIC_COUNT, 0.0),
    output: @moondsp.AudioBuffer::filled(block_size),
    reference: @moondsp.AudioBuffer::filled(block_size),
    residual: @moondsp.AudioBuffer::filled(block_size),
    blocks: 0,
  }
}

///|
priv struct CrackleProbeStream {
  route : CrackleProbeRoute
  block_size : Int32
  mut previous : (Double, Double)?
}

///|
priv enum CrackleProbeSession {
  Empty
  Completed(CrackleProbeResult)
  Streaming(CrackleProbeStream, CrackleProbeResult)
}

///|
fn CrackleProbeSession::result(
  self : CrackleProbeSession,
) -> CrackleProbeResult? {
  match self {
    Empty => None
    Completed(result) | Streaming(_, result) => Some(result)
  }
}

///|
priv struct CrackleProbeState {
  mut session : CrackleProbeSession
  mut last_error : CrackleProbeError?
}

///|
let crackle_probe : CrackleProbeState = { session: Empty, last_error: None, }

///|
fn run_probe_boundary(f : () -> Unit raise CrackleProbeError) -> Bool {
  try f() catch {
    error => {
      crackle_probe.last_error = Some(error)
      false
    }
  } noraise {
    _ => {
      crackle_probe.last_error = None
      true
    }
  }
}

///|
#export_name("crackle_probe_reset")
pub fn crackle_probe_reset() -> Unit {
  crackle_probe.session = Empty
  crackle_probe.last_error = None
}

///|
/// Run a crackle probe. Route ids:
/// 0 = direct tick_waveform loop; 1 = direct fill_waveform;
/// 2 = PatchRuntime oscillator with constant frequency;
/// 3 = PatchRuntime oscillator with frequency parameter control;
/// 4 = VoicePool note_on(Map([(Note, freq)])) binding to oscillator frequency;
/// 5 = VoicePool browser-synth-shape clone with selectable waveform.
/// Waveform ids: 0=Sine, 1=Saw, 2=Square, 3=Triangle.
/// Route 5 has no direct oscillator reference; residual metrics are disabled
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
  crackle_probe.session = Empty
  run_probe_boundary(() => {
    let input = crackle_probe_validate_inputs(
      route_id,
      waveform_id,
      freq_hz,
      sample_rate,
      block_size,
      block_count~,
    )
    let stream = CrackleProbeStream::create(input)
    let result = CrackleProbeResult::new(input.block_size, block_count)
    for _ in 0..<block_count {
      stream.process_block(result)
    }
    crackle_probe.session = Completed(result)
  })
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
  crackle_probe.session = Empty
  run_probe_boundary(() => {
    let input = crackle_probe_validate_inputs(
      route_id, waveform_id, freq_hz, sample_rate, block_size,
    )
    let stream = CrackleProbeStream::create(input)
    let result = CrackleProbeResult::new(
      input.block_size,
      CRACKLE_PROBE_MAX_BLOCK_COUNT,
    )
    crackle_probe.session = Streaming(stream, result)
  })
}

///|
/// Process one streaming render quantum initialized by
/// `crackle_probe_stream_init`.
#export_name("crackle_probe_stream_process")
pub fn crackle_probe_stream_process() -> Bool {
  run_probe_boundary(() => {
    guard crackle_probe.session is Streaming(stream, result) else {
      raise StreamNotInitialized
    }
    if result.blocks < 0 || result.blocks >= CRACKLE_PROBE_MAX_BLOCK_COUNT {
      raise InvalidBlockCount
    }
    stream.process_block(result)
  })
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
  guard crackle_probe.session.result() is Some(result) &&
    block_index >= 0 &&
    block_index < result.blocks &&
    metric_id >= 0 &&
    metric_id < CRACKLE_PROBE_METRIC_COUNT else {
    return 0.0
  }
  result.metrics[block_index * CRACKLE_PROBE_METRIC_COUNT + metric_id]
}

///|
/// Read a sample from the last processed block: 0=output, 1=reference,
/// 2=residual. Per-block metrics remain available through `crackle_probe_metric`.
#export_name("crackle_probe_sample")
pub fn crackle_probe_sample(kind_id : Int32, sample_index : Int32) -> Double {
  guard crackle_probe.session.result() is Some(result) else { return 0.0 }
  let buffer = match kind_id {
    0 => result.output
    1 => result.reference
    2 => result.residual
    _ => return 0.0
  }
  if sample_index >= 0 && sample_index < buffer.length() {
    buffer.get(sample_index).to_double()
  } else {
    0.0
  }
}

///|
#export_name("crackle_probe_last_error")
pub fn crackle_probe_last_error() -> Int32 {
  match crackle_probe.last_error {
    Some(error) => error.code()
    None => 0
  }
}

///|
#export_name("crackle_probe_block_count")
pub fn crackle_probe_block_count() -> Int32 {
  match crackle_probe.session.result() {
    Some(result) => result.blocks
    None => 0
  }
}

///|
fn crackle_probe_validate_inputs(
  route_id : Int32,
  waveform_id : Int32,
  freq_hz : Double,
  sample_rate : Double,
  block_size : Int32,
  block_count? : Int32,
) -> CrackleProbeValidatedInput raise CrackleProbeError {
  let route : ProbeRouteKind = match route_id {
    0 => DirectTick
    1 => DirectFill
    2 => CompiledConstant
    3 => CompiledControlled
    4 => VoicePool
    5 => BrowserSynthShape
    _ => raise InvalidRoute
  }
  let waveform = match waveform_id {
    0 => @moondsp.Waveform::Sine
    1 => @moondsp.Waveform::Saw
    2 => @moondsp.Waveform::Square
    3 => @moondsp.Waveform::Triangle
    _ => raise InvalidWaveform
  }
  guard freq_hz > 0.0 else { raise InvalidFreq }
  let sample_rate = @moondsp.SampleRate(sample_rate) catch {
    _ => raise InvalidSampleRate
  }
  let step = @moondsp.PhaseStep::from_hz(freq_hz, sample_rate) catch {
    _ => raise InvalidFreq
  }
  guard block_size > 0 && block_size <= CRACKLE_PROBE_MAX_BLOCK_SIZE else {
    raise InvalidBlockSize
  }
  if block_count is Some(count) {
    guard count > 0 &&
      count <= CRACKLE_PROBE_MAX_BLOCK_COUNT &&
      count <= CRACKLE_PROBE_MAX_TOTAL_SAMPLES / block_size else {
      raise InvalidBlockCount
    }
  }
  let context = @moondsp.DspContext(sample_rate~, block_size~) catch {
    _ => raise InvalidBlockSize
  }
  { route, waveform, freq_hz, step, context, block_size, }
}

///|
fn CrackleProbeStream::create(
  input : CrackleProbeValidatedInput,
) -> CrackleProbeStream raise CrackleProbeError {
  let route = match input.route {
    DirectTick =>
      StreamDirect(
        true,
        input.waveform,
        input.step,
        @moondsp.Oscillator(),
        @moondsp.Oscillator(),
      )
    DirectFill =>
      StreamDirect(
        false,
        input.waveform,
        input.step,
        @moondsp.Oscillator(),
        @moondsp.Oscillator(),
      )
    CompiledConstant => crackle_probe_compiled_route(input, controlled=false)
    CompiledControlled => crackle_probe_compiled_route(input, controlled=true)
    VoicePool => crackle_probe_voice_pool_route(input)
    BrowserSynthShape => crackle_probe_browser_synth_shape_route(input)
  }
  { route, block_size: input.block_size, previous: None, }
}

///|
fn crackle_probe_compiled_route(
  input : CrackleProbeValidatedInput,
  controlled~ : Bool,
) -> CrackleProbeRoute raise CrackleProbeError {
  let template : @moondsp.Patch[Unit] = if controlled {
    try! @moondsp.Patch::build(b => {
      b.oscillator(b.param((), default=0.0), waveform=input.waveform)
    })
  } else {
    try! @moondsp.Patch::build(b => {
      b.oscillator(b.constant(input.freq_hz), waveform=input.waveform)
    })
  }
  let graph = @moondsp.PatchRuntime(template, input.context, channels=Mono) catch {
    _ => raise CompileFailed
  }
  if controlled && !(graph.set((), input.freq_hz) is Applied) {
    raise ControlFailed
  }
  StreamCompiled(input.waveform, input.step, graph, @moondsp.Oscillator())
}

///|
fn start_single_voice(
  patch : @moondsp.Patch[@moondsp.Control],
  context : @moondsp.DspContext,
  freq_hz : Double,
) -> @moondsp.VoicePool[@moondsp.Control] raise CrackleProbeError {
  let pool = @moondsp.VoicePool(
    patch,
    context,
    max_voices=1,
    gate_key=@moondsp.Control::Gate,
  ) catch {
    _ => raise CompileFailed
  }
  let controls : Map[@moondsp.Control, Double] = Map([(Note, freq_hz)])
  guard pool.note_on(controls, value=map_control_value).is_started() else {
    raise NoteOnFailed
  }
  pool
}

///|
fn crackle_probe_voice_pool_route(
  input : CrackleProbeValidatedInput,
) -> CrackleProbeRoute raise CrackleProbeError {
  let patch : @moondsp.Patch[@moondsp.Control] = try! @moondsp.Patch::build(b => {
    b.oscillator(
      b.param(@moondsp.Control::Note, default=0.0),
      waveform=input.waveform,
    )
  })
  let pool = start_single_voice(patch, input.context, input.freq_hz)
  StreamVoicePool(
    input.waveform,
    input.step,
    pool,
    @moondsp.AudioBuffer::filled(input.block_size),
    @moondsp.Oscillator(),
    @moondsp.PanPosition::assume_valid(0.0).gains().left,
  )
}

///|
fn crackle_probe_browser_synth_shape_route(
  input : CrackleProbeValidatedInput,
) -> CrackleProbeRoute raise CrackleProbeError {
  let patch : @moondsp.Patch[@moondsp.Control] = try! @moondsp.Patch::build(b => {
    let osc = b.oscillator(
      b.param(@moondsp.Control::Note, default=0.0),
      waveform=input.waveform,
    )
    let env = b.adsr(
      gate=b.gate(@moondsp.Control::Gate),
      attack=0.002,
      decay=0.8,
      sustain=0.08,
      release=0.02,
    )
    osc.shaped_by(env, level=0.5).lowpass(cutoff_hz=8000.0, q=0.707)
  })
  let pool = start_single_voice(patch, input.context, input.freq_hz)
  StreamBrowserSynthShape(pool, @moondsp.AudioBuffer::filled(input.block_size))
}

///|
fn CrackleProbeStream::process_block(
  self : CrackleProbeStream,
  result : CrackleProbeResult,
) -> Unit {
  let { output, reference, residual, metrics, .. } = result
  let block_index = result.blocks
  let block_size = self.block_size
  let sanitized_count = match self.route {
    StreamDirect(tick_each_sample, waveform, step, output_osc, reference_osc) => {
      if tick_each_sample {
        for i in 0..<block_size {
          output.set(i, output_osc.tick_waveform(waveform~, step~))
        }
      } else {
        output_osc.fill_waveform(output.mut_view(), waveform~, step~)
      }
      reference_osc.fill_waveform(reference.mut_view(), waveform~, step~)
      0
    }
    StreamCompiled(waveform, step, graph, reference_osc) => {
      graph.process()
      crackle_probe_copy_buffer(graph.output().left(), output, block_size)
      reference_osc.fill_waveform(reference.mut_view(), waveform~, step~)
      graph.last_sanitized_count()
    }
    StreamVoicePool(waveform, step, pool, right, reference_osc, left_gain) => {
      output.fill(0.0)
      right.fill(0.0)
      pool.process(
        output=try! @moondsp.MutStereoView(
          left=output.mut_view(),
          right=right.mut_view(),
        ),
      )
      reference_osc.fill_waveform(reference.mut_view(), waveform~, step~)
      crackle_probe_scale_buffer(reference, block_size, left_gain)
      pool.last_sanitized_count()
    }
    StreamBrowserSynthShape(pool, right) => {
      output.fill(0.0)
      right.fill(0.0)
      pool.process(
        output=try! @moondsp.MutStereoView(
          left=output.mut_view(),
          right=right.mut_view(),
        ),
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
    self.previous,
  )
  self.previous = Some(
    (
      output.get(block_size - 1).to_double(),
      reference.get(block_size - 1).to_double(),
    ),
  )
  result.blocks = block_index + 1
}

///|
fn crackle_probe_copy_buffer(
  source : ArrayView[Float],
  target : @moondsp.AudioBuffer,
  block_size : Int32,
) -> Unit {
  for i in 0..<block_size {
    target.set(i, source[i])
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
  previous : (Double, Double)?,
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
    if sample.is_nan() || sample.is_inf() {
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
  let (boundary_step_abs, reference_boundary_step_abs) = match previous {
    Some((previous_output, previous_reference)) =>
      (
        (output.get(0).to_double() - previous_output).abs(),
        (reference.get(0).to_double() - previous_reference).abs(),
      )
    None => (0.0, 0.0)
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
