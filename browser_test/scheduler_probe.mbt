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
const SCHEDULER_PROBE_DEFAULT_GAIN : Float = 0.5

///|
const SCHEDULER_PROBE_SUPPORTED_PATTERN : String = "note(\"60 64 67\")"

///|
const SCHEDULER_PROBE_UNSUPPORTED_PATTERN_ERROR : String = "browser_test scheduler comparison supports note(\"60 64 67\") only"

///|
priv enum ActiveNotes {
  Silent
  Pending(Array[Double])
  Playing
}

///|
priv struct SchedulerProbeRuntime {
  pool : @moondsp.VoicePool[@moondsp.Control]
  output : @moondsp.StereoBuffer
  mut active : ActiveNotes
}

///|
priv struct SchedulerProbeState {
  mut runtime : SchedulerProbeRuntime?
  mut gain : Float
  pattern_input_chars : Array[Int32]
  mut last_error : String
  mut pending : Array[Double]?
}

///|
let scheduler_probe : SchedulerProbeState = {
  runtime: None,
  gain: SCHEDULER_PROBE_DEFAULT_GAIN,
  pattern_input_chars: [],
  last_error: "",
  pending: None,
}

///|
fn scheduler_probe_synth_template(
  waveform : @moondsp.Waveform,
) -> @moondsp.Patch[@moondsp.Control] {
  try! @moondsp.Patch::build(b => {
    let osc = b.oscillator(
      b.param(@moondsp.Control::Note, default=440.0),
      waveform~,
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
}

///|
fn reset_scheduler_probe_graph() -> Unit {
  scheduler_probe.pending = None
  scheduler_probe.runtime = None
  scheduler_probe.gain = SCHEDULER_PROBE_DEFAULT_GAIN
  scheduler_probe.pattern_input_chars.clear()
  scheduler_probe.last_error = ""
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
  let bound = scheduler_probe_synth_template(waveform)
  try
    @moondsp.VoicePool(
      bound,
      ctx,
      max_voices=24,
      gate_key=@moondsp.Control::Gate,
    )
  catch {
    _ => {
      reset_scheduler_probe_graph()
      false
    }
  } noraise {
    pool => {
      scheduler_probe.runtime = Some({
        pool,
        output: @moondsp.StereoBuffer::filled(block_size),
        active: Silent,
      })
      scheduler_probe.gain = SCHEDULER_PROBE_DEFAULT_GAIN
      scheduler_probe.last_error = ""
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
    if c.to_char() is Some(ch) {
      buf.write_char(ch)
    }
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
#export_name("clear_playback_input")
pub fn clear_playback_input() -> Unit {
  scheduler_probe.pattern_input_chars.clear()
}

///|
#export_name("push_playback_char")
pub fn push_playback_char(code : Int32) -> Unit {
  scheduler_probe.pattern_input_chars.push(code)
}

///|
#export_name("player_restart_input")
pub fn player_restart_input() -> Int32 {
  defer scheduler_probe.pattern_input_chars.clear()
  let wire = scheduler_probe_input_chars_to_string(
    scheduler_probe.pattern_input_chars,
  )
  let notes = try {
    match @json.parse(wire) {
      Object({ "schema": Number(2, ..), "text": String(text), .. } as fields) if fields.length() ==
        2 => scheduler_probe_pattern_notes(text)
      _ => None
    }
  } catch {
    _ => None
  }
  match notes {
    Some(notes) => {
      scheduler_probe.pending = Some(notes)
      scheduler_probe.last_error = ""
      0
    }
    None => {
      scheduler_probe.last_error = SCHEDULER_PROBE_UNSUPPORTED_PATTERN_ERROR
      1
    }
  }
}

///|
fn scheduler_probe_start_notes(
  runtime : SchedulerProbeRuntime,
  notes : Array[Double],
) -> Bool {
  for freq in notes {
    let controls : Map[@moondsp.Control, Double] = Map([(Note, freq)])
    if !runtime.pool.note_on(controls, value=map_control_value).is_started() {
      scheduler_probe.last_error = "browser_test scheduler comparison note_on failed"
      return false
    }
  }
  runtime.active = Playing
  true
}

///|
#export_name("process_scheduler_block")
pub fn process_scheduler_block() -> Bool {
  match scheduler_probe.runtime {
    Some(runtime) => {
      if scheduler_probe.pending is Some(notes) {
        runtime.pool.note_off_all()
        runtime.active = Pending(notes)
        scheduler_probe.pending = None
      }
      match runtime.active {
        Silent => runtime.output.fill(0.0)
        Pending(notes) => {
          if !scheduler_probe_start_notes(runtime, notes) {
            return false
          }
          runtime.pool.process(output=runtime.output.mut_view())
        }
        Playing => runtime.pool.process(output=runtime.output.mut_view())
      }
      let gain = scheduler_probe.gain
      let left = runtime.output.left()
      let right = runtime.output.right()
      for i in 0..<runtime.output.length() {
        left.set(i, left.get(i) * gain)
        right.set(i, right.get(i) * gain)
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
    scheduler_probe.runtime.map(r => r.output.left()),
  )
}

///|
#export_name("scheduler_right_sample")
pub fn scheduler_right_sample(index : Int32) -> Double {
  scheduler_probe_checked_sample(
    index,
    scheduler_probe.runtime.map(r => r.output.right()),
  )
}

///|
#export_name("get_playback_error_length")
pub fn get_playback_error_length() -> Int32 {
  scheduler_probe.last_error.length()
}

///|
#export_name("get_playback_error_char")
pub fn get_playback_error_char(index : Int32) -> Int32 {
  scheduler_probe.last_error.get(index).map_or(0, UInt16::to_int)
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
  scheduler_probe.gain = Float::from_double(gain)
  true
}

///|
fn map_control_value(
  controls : Map[@moondsp.Control, Double],
  key : @moondsp.Control,
) -> @moondsp.ControlValue {
  match controls.get(key) {
    Some(v) => @moondsp.ControlValue(v)
    None => @moondsp.ControlValue::absent()
  }
}
