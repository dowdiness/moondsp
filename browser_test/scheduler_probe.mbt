// Test-only browser synth-shape wrappers for #212. These exports live in
// moonbit_dsp_test.wasm so Playwright can compare the production Triangle
// browser synth shape with an equivalent true-Sine shape without changing
// production browser playback.
//
// The production wasm scheduler probe still drives the real Mini -> scheduler
// path. This browser_test helper intentionally stays behind the repository's
// browser_test boundary by using only the root @moondsp facade; it accepts the
// fixed note pattern used by the Triangle-vs-Sine comparison and renders it
// through VoicePool with the browser synth shape.

///|
const SCHEDULER_PROBE_DEFAULT_GAIN : Double = 0.5

///|
const SCHEDULER_PROBE_SUPPORTED_PATTERN : String = "note(\"60 64 67\")"

///|
const SCHEDULER_PROBE_UNSUPPORTED_PATTERN_ERROR : String = "browser_test scheduler comparison supports note(\"60 64 67\") only"

///|
priv struct SchedulerProbeRuntime {
  context : @moondsp.DspContext
  pool : @moondsp.VoicePool
  left : @moondsp.AudioBuffer
  right : @moondsp.AudioBuffer
}

///|
let scheduler_probe_runtime : @ref.Ref[SchedulerProbeRuntime?] = Ref(None)

///|
let scheduler_probe_active_notes : @ref.Ref[Array[Double]?] = Ref(None)

///|
let scheduler_probe_voices_started : @ref.Ref[Bool] = Ref(false)

///|
let scheduler_probe_gain : @ref.Ref[Double] = Ref(SCHEDULER_PROBE_DEFAULT_GAIN)

///|
let scheduler_probe_pattern_input_chars : Array[Int32] = []

///|
let scheduler_probe_last_error : @ref.Ref[String] = Ref("")

///|
fn scheduler_probe_synth_template(
  waveform : @moondsp.Waveform,
) -> @moondsp.GraphDocument {
  try! @moondsp.GraphDocument::of([
    ("osc", @moondsp.DspNode::oscillator(waveform, 440.0)),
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
  ])
}

///|
fn reset_scheduler_probe_graph() -> Unit {
  scheduler_probe_pending.val = None
  scheduler_probe_runtime.val = None
  scheduler_probe_active_notes.val = None
  scheduler_probe_voices_started.val = false
  scheduler_probe_gain.val = SCHEDULER_PROBE_DEFAULT_GAIN
  scheduler_probe_pattern_input_chars.clear()
  scheduler_probe_last_error.val = ""
}

///|
fn init_scheduler_probe_graph_with_waveform(
  sample_rate : Double,
  block_size : Int32,
  waveform : @moondsp.Waveform,
) -> Bool {
  if block_size <= 0 {
    reset_scheduler_probe_graph()
    return false
  }
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(sample_rate),
    block_size~,
  ) catch {
    _ => {
      reset_scheduler_probe_graph()
      return false
    }
  }
  let bindings = [
    @moondsp.ControlBinding::graph(
      key=@moondsp.Control::Note,
      node="osc",
      param=@moondsp.GraphParam::Frequency,
    ),
    @moondsp.ControlBinding::gate(key=@moondsp.Control::Gate, node="env"),
  ]
  let bound = @moondsp.BoundTemplate::of(
    @moondsp.AnalyzedGraph::analyze(scheduler_probe_synth_template(waveform)),
    bindings,
  ) catch {
    _ => {
      reset_scheduler_probe_graph()
      return false
    }
  }
  try @moondsp.VoicePool(bound, ctx, max_voices=24) catch {
    _ => {
      reset_scheduler_probe_graph()
      false
    }
  } noraise {
    pool => {
      scheduler_probe_runtime.val = Some({
        context: ctx,
        pool,
        left: @moondsp.AudioBuffer::filled(block_size),
        right: @moondsp.AudioBuffer::filled(block_size),
      })
      scheduler_probe_active_notes.val = None
      scheduler_probe_voices_started.val = false
      scheduler_probe_gain.val = SCHEDULER_PROBE_DEFAULT_GAIN
      scheduler_probe_last_error.val = ""
      true
    }
  }
}

///|
/// Initialize the test scheduler-compatible wrapper with the same Triangle
/// synth waveform used by production browser playback.
#export_name("init_scheduler_graph")
pub fn init_scheduler_graph(sample_rate : Double, block_size : Int32) -> Bool {
  init_scheduler_probe_graph_with_waveform(
    sample_rate,
    block_size,
    @moondsp.Waveform::Triangle,
  )
}

///|
/// Initialize the test scheduler-compatible wrapper with a true-Sine synth
/// waveform while keeping the browser synth shape otherwise identical to
/// production.
#export_name("init_scheduler_sine_graph")
pub fn init_scheduler_sine_graph(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  init_scheduler_probe_graph_with_waveform(
    sample_rate,
    block_size,
    @moondsp.Waveform::Sine,
  )
}

///|
fn scheduler_probe_input_chars_to_string(chars : Array[Int32]) -> String {
  let buf = StringBuilder()
  for c in chars {
    buf.write_char(c.unsafe_to_char())
  }
  buf.to_string()
}

///|
fn scheduler_probe_pattern_notes(text : String) -> Array[Double]? {
  if text == SCHEDULER_PROBE_SUPPORTED_PATTERN {
    // MIDI 60, 64, 67. Use constants to keep this boundary-compatible helper
    // independent of the pattern/mini packages under test by production wasm.
    Some([261.6255653005986, 329.6275569128699, 391.99543598174927])
  } else {
    None
  }
}

///|
let scheduler_probe_pending : @ref.Ref[Array[Double]?] = Ref(None)

///|
#export_name("clear_playback_input")
pub fn clear_playback_input() -> Unit {
  scheduler_probe_pattern_input_chars.clear()
}

///|
#export_name("push_playback_char")
pub fn push_playback_char(code : Int32) -> Unit {
  scheduler_probe_pattern_input_chars.push(code)
}

///|
#export_name("player_restart_input")
pub fn player_restart_input() -> Int32 {
  let wire = scheduler_probe_input_chars_to_string(
    scheduler_probe_pattern_input_chars,
  )
  scheduler_probe_pattern_input_chars.clear()
  let notes = try {
    match @json.parse(wire) {
      Object(fields) =>
        match (fields.get("schema"), fields.get("text"), fields.length()) {
          (Some(Number(2, ..)), Some(String(text)), 2) =>
            scheduler_probe_pattern_notes(text)
          _ => None
        }
      _ => None
    }
  } catch {
    _ => None
  }
  match notes {
    Some(notes) => {
      scheduler_probe_pending.val = Some(notes)
      scheduler_probe_last_error.val = ""
      0
    }
    None => {
      scheduler_probe_last_error.val = SCHEDULER_PROBE_UNSUPPORTED_PATTERN_ERROR
      1
    }
  }
}

///|
fn scheduler_probe_start_notes(
  runtime : SchedulerProbeRuntime,
  notes : Array[Double],
) -> Bool {
  if scheduler_probe_voices_started.val {
    return true
  }
  let handle = @moondsp.NoteStart()
  for freq in notes {
    let controls : Map[@moondsp.Control, Double] = Map([(Note, freq)])
    if runtime.pool.note_on(controls, handle) is Some(_) {
      scheduler_probe_last_error.val = "browser_test scheduler comparison note_on failed"
      return false
    }
  }
  scheduler_probe_voices_started.val = true
  true
}

///|
#export_name("process_scheduler_block")
pub fn process_scheduler_block() -> Bool {
  match scheduler_probe_runtime.val {
    Some(runtime) => {
      match scheduler_probe_pending.val {
        Some(notes) => {
          runtime.pool.note_off_all()
          scheduler_probe_active_notes.val = Some(notes)
          scheduler_probe_voices_started.val = false
          scheduler_probe_pending.val = None
        }
        None => ()
      }

      match scheduler_probe_active_notes.val {
        Some(notes) => {
          if !scheduler_probe_start_notes(runtime, notes) {
            return false
          }
          runtime.pool.process(runtime.context, runtime.left, runtime.right)
        }
        None => {
          runtime.left.fill(0.0)
          runtime.right.fill(0.0)
        }
      }
      let gain = scheduler_probe_gain.val
      for i in 0..<runtime.left.length() {
        runtime.left.set(i, runtime.left.get(i) * Float::from_double(gain))
        runtime.right.set(i, runtime.right.get(i) * Float::from_double(gain))
      }
      true
    }
    None => false
  }
}

///|
fn scheduler_probe_checked_sample(
  index : Int32,
  buffer : @moondsp.AudioBuffer?,
) -> Double {
  match buffer {
    Some(output) if index >= 0 && index < output.length() =>
      output.get(index).to_double()
    _ => 0.0
  }
}

///|
#export_name("scheduler_left_sample")
pub fn scheduler_left_sample(index : Int32) -> Double {
  scheduler_probe_checked_sample(
    index,
    match scheduler_probe_runtime.val {
      Some(runtime) => Some(runtime.left)
      None => None
    },
  )
}

///|
#export_name("scheduler_right_sample")
pub fn scheduler_right_sample(index : Int32) -> Double {
  scheduler_probe_checked_sample(
    index,
    match scheduler_probe_runtime.val {
      Some(runtime) => Some(runtime.right)
      None => None
    },
  )
}

///|
#export_name("get_playback_error_length")
pub fn get_playback_error_length() -> Int32 {
  scheduler_probe_last_error.val.length()
}

///|
#export_name("get_playback_error_char")
pub fn get_playback_error_char(index : Int32) -> Int32 {
  let message = scheduler_probe_last_error.val
  if index < 0 || index >= message.length() {
    0
  } else {
    message[index].to_int()
  }
}

///|
#export_name("get_browser_error_length")
pub fn get_browser_error_length() -> Int32 {
  0
}

///|
#export_name("get_browser_error_char")
pub fn get_browser_error_char(_index : Int32) -> Int32 {
  0
}

///|
#export_name("set_scheduler_bpm")
pub fn set_scheduler_bpm(_bpm : Double) -> Unit {
  ()
}

///|
#export_name("set_scheduler_gain")
pub fn set_scheduler_gain(gain : Double) -> Bool {
  guard gain >= 0.0 && gain <= 1.0 else { return false }
  scheduler_probe_gain.val = gain
  true
}
