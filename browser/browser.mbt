/// # Threading Contract for Browser WASM Exports
///
/// All exported functions assume **single-threaded access** per graph variant.
/// The module-level state below carries mutable graph state across JavaScript
/// calls and provide no synchronization primitives.
///
/// ## Expected call pattern
///
/// 1. **`init_*_graph(sample_rate, block_size)`** -- call once from the main
///    thread before audio starts. This allocates the graph and context; the
///    graph owns its output buffers.
/// 2. **`process_*_block(...)`** -- call from the AudioWorklet `process()`
///    callback (audio thread). Must not overlap with any other call on the
///    same graph variant.
/// 3. **`queue_*` / `set_*`** -- call from the main thread only between
///    process calls. Use AudioWorklet `port.postMessage` to synchronize.
/// 4. **`*_sample(index)`** -- call only after `process_*_block` returns
///    `true` and before the next process call, to read output samples.
///
/// ## No concurrent access guarantee
///
/// If `init_*` is called while `process_*` is executing, behavior is
/// undefined (potential use-after-free of graph state). The same applies to
/// any pair of exported functions that touch the same module-level state
/// concurrently.
///
/// ## Re-initialization
///
/// Calling `init_*` with different `sample_rate`/`block_size` rebuilds the
/// graph from scratch; the old graph is discarded. This must never happen
/// during a `process_*` call.

///|
priv struct DemoSlot {
  mut source : DemoSource?
}

///|
let demo : DemoSlot = { source: None, }

// ---------------------------------------------------------------------------
// Shared constants
// ---------------------------------------------------------------------------

///|
const BROWSER_COMPILED_DEFAULT_FREQ : Double = 440.0

///|
const BROWSER_COMPILED_DEFAULT_GAIN : Double = 0.3

///|
const BROWSER_COMPILED_CLIP_THRESHOLD : Double = 0.95

///|
const BROWSER_COMPILED_DEFAULT_PAN : Double = 0.0

///|
const BROWSER_COMPILED_DEFAULT_CUTOFF : Double = 1800.0

///|
const BROWSER_COMPILED_FILTER_Q : Double = 0.707

///|
const BROWSER_COMPILED_DELAY_CAPACITY : Int32 = 128

///|
const BROWSER_COMPILED_OSC_GAIN : Double = 0.2

///|
const BROWSER_COMPILED_MAX_FEEDBACK_GAIN : Double = 0.95

///|
const BROWSER_HOT_SWAP_OLD_CONSTANT : Double = 0.25

///|
const BROWSER_HOT_SWAP_NEW_CONSTANT : Double = 0.75

///|
const BROWSER_HOT_SWAP_CROSSFADE_SAMPLES : Int32 = 128

///|
const BROWSER_TOPOLOGY_EDIT_INSERTED_GAIN : Double = 0.5

///|
const BROWSER_TOPOLOGY_EDIT_CROSSFADE_SAMPLES : Int32 = 1024

///|
const BROWSER_STEREO_HOT_SWAP_OLD_CONSTANT : Double = 0.25

///|
const BROWSER_STEREO_HOT_SWAP_NEW_CONSTANT : Double = 0.75

///|
const BROWSER_STEREO_HOT_SWAP_CROSSFADE_SAMPLES : Int32 = 128

///|
const BROWSER_STEREO_TOPOLOGY_EDIT_OLD_PAN : Double = 0.0

///|
const BROWSER_STEREO_TOPOLOGY_EDIT_NEW_PAN : Double = 1.0

///|
const BROWSER_STEREO_TOPOLOGY_EDIT_CROSSFADE_SAMPLES : Int32 = 128

// ---------------------------------------------------------------------------
// Demo tick passthrough
// ---------------------------------------------------------------------------

///|
/// Initialize the browser demo oscillator at `sample_rate`.
#export_name("init_demo")
pub fn init_demo(sample_rate : Double) -> Bool {
  let rate = @moondsp.SampleRate(sample_rate) catch {
    error => {
      demo.source = None
      return set_browser_init_error("demo.init", Some("\{error}"))
    }
  }
  demo.source = Some(DemoSource(rate))
  clear_browser_error()
  true
}

///|
/// Reset browser demo state.
#export_name("reset_phase")
pub fn reset_phase() -> Unit {
  match demo.source {
    Some(source) => source.reset()
    None => ()
  }
  reset_compiled_graph()
  reset_compiled_hot_swap_graph()
  reset_compiled_topology_edit_graph()
  reset_compiled_stereo_graph()
  reset_compiled_stereo_hot_swap_graph()
  reset_compiled_stereo_topology_edit_graph()
  reset_scheduler_graph()
}

///|
/// Generate one sine sample for the browser demo.
#export_name("tick")
pub fn tick(freq_hz~ : Double) -> Double {
  match demo.source {
    Some(source) => source.tick_source(source_id=0, freq_hz~).to_double()
    None => 0.0
  }
}

///|
/// Generate one sample from the selected browser demo source.
#export_name("tick_source")
pub fn tick_source(source_id~ : Int32, freq_hz~ : Double) -> Double {
  match demo.source {
    Some(source) => source.tick_source(source_id~, freq_hz~).to_double()
    None => 0.0
  }
}

// ---------------------------------------------------------------------------
// Shared helpers
// ---------------------------------------------------------------------------

///|
/// Whether the stereo feedback loop stays stable at loop gain `gain`.
fn is_feedback_gain(gain : Double) -> Bool {
  gain >= 0.0 && gain <= BROWSER_COMPILED_MAX_FEEDBACK_GAIN
}
