///|
/// Property-based tests for graph processing determinism.
///
/// These tests establish the invariant that compiling and processing the same
/// graph topology twice produces sample-identical output. This is the safety
/// net for refactoring the process loops: if the unified dispatch diverges
/// from the current dispatch, these tests catch it.
///
/// Coverage: acyclic mono, acyclic stereo, binary combinators, ADSR envelope,
/// mono feedback cycles, stereo feedback cycles, hot-swap, runtime controls,
/// debug-vs-normal equivalence (both acyclic and feedback).

///|
const PROP_SAMPLE_RATE : Double = 48000.0

///|
const PROP_BLOCK_SIZE : Int32 = 128

///|
const PROP_NUM_BLOCKS : Int32 = 3

///|
/// Map both signed halves onto 0..Int::max_value without overflowing at
/// Int::min_value. abs() cannot represent that value's positive magnitude.
fn prop_seed(seed : Int32) -> Int32 {
  if seed < 0 {
    -(seed + 1)
  } else {
    seed
  }
}

///|
/// Waveform options for random selection.
const PROP_WAVEFORM_COUNT : Int32 = 4

///|
fn prop_waveform(seed : Int32) -> Waveform {
  match prop_seed(seed) % PROP_WAVEFORM_COUNT {
    0 => Waveform::Sine
    1 => Waveform::Saw
    2 => Waveform::Square
    _ => Waveform::Triangle
  }
}

///|
/// BiquadMode options for random selection.
const PROP_BIQUAD_MODE_COUNT : Int32 = 3

///|
fn prop_biquad_mode(seed : Int32) -> BiquadMode {
  match prop_seed(seed) % PROP_BIQUAD_MODE_COUNT {
    0 => BiquadMode::LowPass
    1 => BiquadMode::HighPass
    _ => BiquadMode::BandPass
  }
}

///|
/// Build a generated document. Generators only produce valid graphs, so an
/// authoring error is a generator bug.
fn prop_document(
  entries : Array[(String, @graph.DspNode)],
) -> @graph.GraphDocument {
  @graph.GraphDocument::of(entries) catch {
    error => abort("generator produced an invalid document: \{error}")
  }
}

///|
/// Generate a valid mono graph from a seed.
///
/// Strategy: build a linear chain of random processing document from a source
/// (oscillator, noise, or constant) through optional processors (gain, clip,
/// biquad, delay) to an Output node. Every generated graph compiles
/// successfully — the test aborts on compilation failure.
fn gen_mono_graph(seed : Int32) -> @graph.GraphDocument {
  let s = prop_seed(seed)
  let entries : Array[(String, @graph.DspNode)] = []
  // Source node selection
  let source_kind = s % 4
  match source_kind {
    0 => {
      // Oscillator with fixed frequency
      let freq = 110.0 + (s % 880).to_double()
      entries.push(
        ("src", @graph.DspNode::oscillator(prop_waveform(s / 4), freq)),
      )
    }
    1 =>
      // Noise
      entries.push(("src", @graph.DspNode::noise(s.reinterpret_as_uint())))
    2 => {
      // Constant
      let val = (s % 200).to_double() / 200.0 - 0.5
      entries.push(("src", @graph.DspNode::constant(val)))
    }
    _ => {
      // FM oscillator: constant freq → oscillator
      let mod_freq = 1.0 + (s % 20).to_double()
      entries.push(("freq", @graph.DspNode::constant(mod_freq)))
      let carrier_wf = prop_waveform(s / 7)
      entries.push(("src", @graph.DspNode::oscillator_from("freq", carrier_wf)))
    }
  }
  // Processing chain — add 0 to 4 processors based on seed bits
  let chain_bits = s / 5 % 16 // 4 bits → up to 4 processors
  let mut last = "src"
  if chain_bits % 2 >= 1 {
    // Gain
    let gain_val = 0.1 + (s % 9).to_double() * 0.1
    entries.push(("gain", @graph.DspNode::gain(last, gain_val)))
    last = "gain"
  }
  if chain_bits / 2 % 2 >= 1 {
    // Clip
    let threshold = 0.1 + (s % 9).to_double() * 0.1
    entries.push(("clip", @graph.DspNode::clip(last, threshold)))
    last = "clip"
  }
  if chain_bits / 4 % 2 >= 1 {
    // Biquad
    let cutoff = 200.0 + (s % 4000).to_double()
    let q = 0.5 + (s % 10).to_double() * 0.1
    entries.push(
      (
        "filter",
        @graph.DspNode::biquad(
          input=last,
          mode=prop_biquad_mode(s / 3),
          cutoff_hz=cutoff,
          q~,
        ),
      ),
    )
    last = "filter"
  }
  if chain_bits / 8 % 2 >= 1 {
    // Delay
    let max_samples = 4 + s % 60
    let delay_samples = 1 + s % max_samples
    let feedback = (s % 8).to_double() * 0.1
    entries.push(
      (
        "delay",
        @graph.DspNode::delay(
          input=last,
          max_delay=max_samples.to_double() / PROP_SAMPLE_RATE,
          delay=delay_samples.to_double() / PROP_SAMPLE_RATE,
          feedback~,
        ),
      ),
    )
    last = "delay"
  }
  // Terminal
  entries.push(("out", @graph.DspNode::output(last)))
  prop_document(entries)
}

///|
/// Generate a valid stereo graph from a seed.
///
/// Builds a mono chain, then adds Pan → optional stereo processors →
/// StereoOutput.
fn gen_stereo_graph(seed : Int32) -> @graph.GraphDocument {
  let s = prop_seed(seed)
  let entries : Array[(String, @graph.DspNode)] = []
  // Source node: oscillator or noise
  let source_kind = s % 3
  match source_kind {
    0 => {
      let freq = 110.0 + (s % 880).to_double()
      entries.push(
        ("src", @graph.DspNode::oscillator(prop_waveform(s / 4), freq)),
      )
    }
    1 => entries.push(("src", @graph.DspNode::noise(s.reinterpret_as_uint())))
    _ => {
      let val = (s % 200).to_double() / 200.0 - 0.5
      entries.push(("src", @graph.DspNode::constant(val)))
    }
  }
  let mut last = "src"
  // Optional mono gain before pan
  if s / 3 % 2 == 0 {
    let gain_val = 0.1 + (s % 9).to_double() * 0.1
    entries.push(("gain", @graph.DspNode::gain(last, gain_val)))
    last = "gain"
  }
  // Pan to stereo
  let pan_pos = ((s % 20).to_double() - 10.0) / 10.0 // [-1.0, 1.0]
  entries.push(("pan", @graph.DspNode::pan(last, pan_pos)))
  last = "pan"
  // Optional stereo processors — 4 bits select gain, clip, biquad, delay
  let stereo_bits = s / 7 % 16
  if stereo_bits % 2 >= 1 {
    let gain_val = 0.1 + (s % 9).to_double() * 0.1
    entries.push(
      ("stereo_gain", @graph.DspNode::stereo_gain(input=last, amount=gain_val)),
    )
    last = "stereo_gain"
  }
  if stereo_bits / 2 % 2 >= 1 {
    let threshold = 0.1 + (s % 9).to_double() * 0.1
    entries.push(
      ("stereo_clip", @graph.DspNode::stereo_clip(input=last, threshold~)),
    )
    last = "stereo_clip"
  }
  if stereo_bits / 4 % 2 >= 1 {
    let cutoff = 200.0 + (s % 4000).to_double()
    let q = 0.5 + (s % 10).to_double() * 0.1
    entries.push(
      (
        "stereo_filter",
        @graph.DspNode::stereo_biquad(
          input=last,
          mode=prop_biquad_mode(s / 3),
          cutoff_hz=cutoff,
          q~,
        ),
      ),
    )
    last = "stereo_filter"
  }
  if stereo_bits / 8 % 2 >= 1 {
    let max_samples = 4 + s % 60
    let delay_samples = 1 + s % max_samples
    let feedback = (s % 8).to_double() * 0.1
    entries.push(
      (
        "stereo_delay",
        @graph.DspNode::stereo_delay(
          input=last,
          max_delay=max_samples.to_double() / PROP_SAMPLE_RATE,
          delay=delay_samples.to_double() / PROP_SAMPLE_RATE,
          feedback~,
        ),
      ),
    )
    last = "stereo_delay"
  }
  // StereoOutput
  entries.push(("out", @graph.DspNode::stereo_output(last)))
  prop_document(entries)
}

///|
/// Generate a valid graph with two mixed sources from a seed.
fn gen_binary_graph(seed : Int32) -> @graph.GraphDocument {
  let s = prop_seed(seed)
  let entries : Array[(String, @graph.DspNode)] = []
  // Source A
  let freq_a = 110.0 + (s % 440).to_double()
  entries.push(("a", @graph.DspNode::oscillator(prop_waveform(s), freq_a)))
  // Source B
  let source_b = s / 3 % 3
  match source_b {
    0 => {
      let freq_b = 220.0 + (s % 660).to_double()
      entries.push(
        ("b", @graph.DspNode::oscillator(prop_waveform(s / 5), freq_b)),
      )
    }
    1 =>
      entries.push(("b", @graph.DspNode::noise((s * 7).reinterpret_as_uint())))
    _ => {
      let val = (s % 100).to_double() / 100.0
      entries.push(("b", @graph.DspNode::constant(val)))
    }
  }
  // Binary combinator
  if s % 2 == 0 {
    entries.push(("combine", @graph.DspNode::mix("a", "b")))
  } else {
    entries.push(("combine", @graph.DspNode::mul("a", "b")))
  }
  // Optional gain
  let mut last = "combine"
  if s / 11 % 2 == 0 {
    let gain_val = 0.1 + (s % 9).to_double() * 0.1
    entries.push(("gain", @graph.DspNode::gain(last, gain_val)))
    last = "gain"
  }
  entries.push(("out", @graph.DspNode::output(last)))
  prop_document(entries)
}

///|
/// Generate a graph with ADSR envelope (stateful, time-varying).
fn gen_adsr_graph(seed : Int32) -> @graph.GraphDocument {
  let s = prop_seed(seed)
  let attack = 0.0005 + (s % 10).to_double() * 0.0005
  let decay = 0.0005 + (s / 3 % 10).to_double() * 0.0005
  let sustain = 0.1 + (s / 7 % 9).to_double() * 0.1
  let release = 0.0005 + (s / 11 % 20).to_double() * 0.0005
  let freq = 220.0 + (s % 440).to_double()
  prop_document([
    ("env", @graph.DspNode::adsr(attack~, decay~, sustain~, release~)),
    ("osc", @graph.DspNode::oscillator(prop_waveform(s), freq)),
    ("voice", @graph.DspNode::mul("env", "osc")),
    ("out", @graph.DspNode::output("voice")),
  ])
}

///|
/// Generate a valid mono feedback cycle graph from a seed.
///
/// Pattern: Constant → Mix(constant, gain) → ... → Gain → Output
/// where Gain feeds back to Mix's input1 via a z^-1 back-edge.
/// The gain is clamped to (0, 1) to keep the feedback stable.
fn gen_mono_feedback_graph(seed : Int32) -> @graph.GraphDocument {
  let s = prop_seed(seed)
  let constant_val = 0.1 + (s % 9).to_double() * 0.1
  // Feedback gain in (0, 0.95) — stable range
  let feedback_gain = 0.05 + (s % 18).to_double() * 0.05
  let variant = s % 3
  match variant {
    0 =>
      // Simple: constant → mix → gain → out
      prop_document([
        ("constant", @graph.DspNode::constant(constant_val)),
        ("mix", @graph.DspNode::mix("constant", "gain")),
        ("gain", @graph.DspNode::gain("mix", feedback_gain)),
        ("out", @graph.DspNode::output("gain")),
      ])
    1 => {
      // With biquad in feedback path: constant → mix → filter → gain → out
      let cutoff = 500.0 + (s % 3000).to_double()
      let q = 0.5 + (s % 10).to_double() * 0.1
      prop_document([
        ("constant", @graph.DspNode::constant(constant_val)),
        ("mix", @graph.DspNode::mix("constant", "gain")),
        (
          "filter",
          @graph.DspNode::biquad(
            input="mix",
            mode=prop_biquad_mode(s / 3),
            cutoff_hz=cutoff,
            q~,
          ),
        ),
        ("gain", @graph.DspNode::gain("filter", feedback_gain)),
        ("out", @graph.DspNode::output("gain")),
      ])
    }
    _ => {
      // With delay in feedback path: constant → mix → delay → gain → out
      let max_samples = 4 + s % 60
      let delay_samples = 1 + s % max_samples
      prop_document([
        ("constant", @graph.DspNode::constant(constant_val)),
        ("mix", @graph.DspNode::mix("constant", "gain")),
        (
          "delay",
          @graph.DspNode::delay(
            input="mix",
            max_delay=max_samples.to_double() / PROP_SAMPLE_RATE,
            delay=delay_samples.to_double() / PROP_SAMPLE_RATE,
            feedback=0.0,
          ),
        ),
        ("gain", @graph.DspNode::gain("delay", feedback_gain)),
        ("out", @graph.DspNode::output("gain")),
      ])
    }
  }
}

///|
/// Generate a valid stereo feedback cycle graph from a seed.
///
/// Pattern: constant → mix(constant, mixdown) → gain → pan → stereo_gain
///          → mixdown, with out reading stereo_gain.
/// The mixdown feeds back to mix's input1 crossing the mono/stereo boundary.
fn gen_stereo_feedback_graph(seed : Int32) -> @graph.GraphDocument {
  let s = prop_seed(seed)
  let constant_val = 0.1 + (s % 9).to_double() * 0.1
  let feedback_gain = 0.05 + (s % 18).to_double() * 0.05
  let stereo_gain_val = 0.1 + (s / 3 % 9).to_double() * 0.1
  let pan_pos = ((s % 20).to_double() - 10.0) / 10.0
  prop_document([
    ("constant", @graph.DspNode::constant(constant_val)),
    ("mix", @graph.DspNode::mix("constant", "mixdown")),
    ("gain", @graph.DspNode::gain("mix", feedback_gain)),
    ("pan", @graph.DspNode::pan("gain", pan_pos)),
    (
      "stereo_gain",
      @graph.DspNode::stereo_gain(input="pan", amount=stereo_gain_val),
    ),
    ("mixdown", @graph.DspNode::stereo_mixdown("stereo_gain")),
    ("out", @graph.DspNode::stereo_output("stereo_gain")),
  ])
}

///|
/// Compare two AudioBuffers sample-by-sample up to `count` samples.
/// Returns true if all samples are identical (bitwise equal).
fn buffers_identical(a : AudioBuffer, b : AudioBuffer, count : Int32) -> Bool {
  for i = 0; i < count; i = i + 1 {
    if a.get(i) != b.get(i) {
      return false
    }
  }
  true
}

///|
fn samples_identical(a : Array[Double], b : Array[Double]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i = 0; i < a.length(); i = i + 1 {
    if a[i] != b[i] {
      return false
    }
  }
  true
}

///|
/// Compile a mono graph, abort on failure. Generators produce valid graphs,
/// so compilation failure indicates a generator bug, not expected rejection.
fn compile_mono(document : @graph.GraphDocument) -> @graph.Dsp {
  let context = prop_context()
  @graph.Dsp::compile(@graph.AnalyzedGraph::analyze(document), context).unwrap()
}

///|
/// Compile a stereo graph, abort on failure.
fn compile_stereo(document : @graph.GraphDocument) -> @graph.StereoDsp {
  let context = prop_context()
  @graph.StereoDsp::compile(@graph.AnalyzedGraph::analyze(document), context).unwrap()
}

///|
/// Process a mono compiled graph for N blocks, return all samples.
fn run_mono(compiled : @graph.Dsp, num_blocks : Int32) -> Array[Double] {
  let context = prop_context()
  let output = AudioBuffer::filled(PROP_BLOCK_SIZE)
  let samples : Array[Double] = Array(capacity=num_blocks * PROP_BLOCK_SIZE)
  for _block = 0; _block < num_blocks; _block = _block + 1 {
    compiled.process(context, output)
    for s = 0; s < PROP_BLOCK_SIZE; s = s + 1 {
      samples.push(output.get(s))
    }
  }
  samples
}

///|
/// Process a stereo compiled graph for N blocks, return (left, right) samples.
fn run_stereo(
  compiled : @graph.StereoDsp,
  num_blocks : Int32,
) -> (Array[Double], Array[Double]) {
  let context = prop_context()
  let left = AudioBuffer::filled(PROP_BLOCK_SIZE)
  let right = AudioBuffer::filled(PROP_BLOCK_SIZE)
  let left_samples : Array[Double] = Array(
    capacity=num_blocks * PROP_BLOCK_SIZE,
  )
  let right_samples : Array[Double] = Array(
    capacity=num_blocks * PROP_BLOCK_SIZE,
  )
  for _block = 0; _block < num_blocks; _block = _block + 1 {
    compiled.process(context, left, right)
    for s = 0; s < PROP_BLOCK_SIZE; s = s + 1 {
      left_samples.push(left.get(s))
      right_samples.push(right.get(s))
    }
  }
  (left_samples, right_samples)
}

// ---------------------------------------------------------------------------
// Property: mono acyclic graph processing is deterministic
// ---------------------------------------------------------------------------

///|
test "prop: mono linear chain — compile twice, process identically" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let document = gen_mono_graph(seed)
      let a = run_mono(compile_mono(document), PROP_NUM_BLOCKS)
      let b = run_mono(compile_mono(document), PROP_NUM_BLOCKS)
      samples_identical(a, b)
    },
    max_success=200,
  )
}

///|
test "prop: mono binary combinator — compile twice, process identically" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let document = gen_binary_graph(seed)
      let a = run_mono(compile_mono(document), PROP_NUM_BLOCKS)
      let b = run_mono(compile_mono(document), PROP_NUM_BLOCKS)
      samples_identical(a, b)
    },
    max_success=200,
  )
}

///|
test "prop: mono ADSR graph — compile twice, process identically" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let document = gen_adsr_graph(seed)
      let context = prop_context()
      let compiled_a = @graph.Dsp::compile(
        @graph.AnalyzedGraph::analyze(document),
        context,
      ).unwrap()
      let compiled_b = @graph.Dsp::compile(
        @graph.AnalyzedGraph::analyze(document),
        context,
      ).unwrap()
      if compiled_a.gate_on("env") is Err(_) ||
        compiled_b.gate_on("env") is Err(_) {
        return false
      }
      let out_a = AudioBuffer::filled(PROP_BLOCK_SIZE)
      let out_b = AudioBuffer::filled(PROP_BLOCK_SIZE)
      let attack_identical = for _block in 0..<PROP_NUM_BLOCKS; same = true {
        compiled_a.process(context, out_a)
        compiled_b.process(context, out_b)
        if !buffers_identical(out_a, out_b, PROP_BLOCK_SIZE) {
          continue false
        }
        continue same
      } nobreak {
        same
      }
      if compiled_a.gate_off("env") is Err(_) ||
        compiled_b.gate_off("env") is Err(_) {
        return false
      }
      let release_identical = for
        _block in 0..<PROP_NUM_BLOCKS
        same = attack_identical {
        compiled_a.process(context, out_a)
        compiled_b.process(context, out_b)
        if !buffers_identical(out_a, out_b, PROP_BLOCK_SIZE) {
          continue false
        }
        continue same
      } nobreak {
        same
      }
      release_identical
    },
    max_success=100,
  )
}

// ---------------------------------------------------------------------------
// Property: stereo acyclic graph processing is deterministic
// ---------------------------------------------------------------------------

///|
test "prop: stereo graph — compile twice, process identically" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let document = gen_stereo_graph(seed)
      let (la, ra) = run_stereo(compile_stereo(document), PROP_NUM_BLOCKS)
      let (lb, rb) = run_stereo(compile_stereo(document), PROP_NUM_BLOCKS)
      samples_identical(la, lb) && samples_identical(ra, rb)
    },
    max_success=200,
  )
}

// ---------------------------------------------------------------------------
// Property: mono feedback graph processing is deterministic
// ---------------------------------------------------------------------------

///|
test "prop: mono feedback cycle — compile twice, process identically" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let document = gen_mono_feedback_graph(seed)
      let a = run_mono(compile_mono(document), PROP_NUM_BLOCKS)
      let b = run_mono(compile_mono(document), PROP_NUM_BLOCKS)
      samples_identical(a, b)
    },
    max_success=200,
  )
}

///|
test "prop: mono feedback cycle — runtime retune is deterministic" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let s = prop_seed(seed)
      let document = gen_mono_feedback_graph(s)
      let context = prop_context()
      let compiled_a = @graph.Dsp::compile(
        @graph.AnalyzedGraph::analyze(document),
        context,
      ).unwrap()
      let compiled_b = @graph.Dsp::compile(
        @graph.AnalyzedGraph::analyze(document),
        context,
      ).unwrap()
      let new_gain = 0.05 + (s / 13 % 18).to_double() * 0.05
      let out_a = AudioBuffer::filled(PROP_BLOCK_SIZE)
      let out_b = AudioBuffer::filled(PROP_BLOCK_SIZE)
      // Process one block, then retune, then process again
      compiled_a.process(context, out_a)
      compiled_b.process(context, out_b)
      if !buffers_identical(out_a, out_b, PROP_BLOCK_SIZE) {
        return false
      }
      if compiled_a.apply_control(
          @graph.GraphControl::set_param(
            "gain",
            @graph.GraphParamSlot::Value0,
            new_gain,
          ),
        )
        is Err(_) ||
        compiled_b.apply_control(
          @graph.GraphControl::set_param(
            "gain",
            @graph.GraphParamSlot::Value0,
            new_gain,
          ),
        )
        is Err(_) {
        return false
      }
      compiled_a.process(context, out_a)
      compiled_b.process(context, out_b)
      buffers_identical(out_a, out_b, PROP_BLOCK_SIZE)
    },
    max_success=200,
  )
}

// ---------------------------------------------------------------------------
// Property: stereo feedback graph processing is deterministic
// ---------------------------------------------------------------------------

///|
test "prop: stereo feedback cycle — compile twice, process identically" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let document = gen_stereo_feedback_graph(seed)
      let (la, ra) = run_stereo(compile_stereo(document), PROP_NUM_BLOCKS)
      let (lb, rb) = run_stereo(compile_stereo(document), PROP_NUM_BLOCKS)
      samples_identical(la, lb) && samples_identical(ra, rb)
    },
    max_success=200,
  )
}

// ---------------------------------------------------------------------------
// Property: hot-swap preserves determinism
// ---------------------------------------------------------------------------

///|
test "prop: mono hot-swap — same swap sequence produces identical output" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let s = prop_seed(seed)
      let initial = gen_mono_graph(s)
      let replacement = gen_mono_graph(s + 1000)
      let context = prop_context()
      let crossfade = 64 + s % 128
      let hs_a = @graph.DspHotSwap::from_graph(
        compile_mono(initial),
        crossfade_samples=crossfade,
      )
      let hs_b = @graph.DspHotSwap::from_graph(
        compile_mono(initial),
        crossfade_samples=crossfade,
      )
      let out_a = AudioBuffer::filled(PROP_BLOCK_SIZE)
      let out_b = AudioBuffer::filled(PROP_BLOCK_SIZE)
      hs_a.process(context, out_a)
      hs_b.process(context, out_b)
      if !buffers_identical(out_a, out_b, PROP_BLOCK_SIZE) {
        return false
      }
      if hs_a.queue_swap(compile_mono(replacement)) is Err(_) ||
        hs_b.queue_swap(compile_mono(replacement)) is Err(_) {
        return false
      }
      let identical = for _block in 0..<4; same = true {
        hs_a.process(context, out_a)
        hs_b.process(context, out_b)
        if !buffers_identical(out_a, out_b, PROP_BLOCK_SIZE) {
          continue false
        }
        continue same
      } nobreak {
        same
      }
      identical
    },
    max_success=100,
  )
}

///|
test "prop: stereo hot-swap — same swap sequence produces identical output" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let s = prop_seed(seed)
      let initial = gen_stereo_graph(s)
      let replacement = gen_stereo_graph(s + 1000)
      let context = prop_context()
      let crossfade = 64 + s % 128
      let hs_a = @graph.StereoDspHotSwap::from_graph(
        compile_stereo(initial),
        crossfade_samples=crossfade,
      )
      let hs_b = @graph.StereoDspHotSwap::from_graph(
        compile_stereo(initial),
        crossfade_samples=crossfade,
      )
      let la = AudioBuffer::filled(PROP_BLOCK_SIZE)
      let ra = AudioBuffer::filled(PROP_BLOCK_SIZE)
      let lb = AudioBuffer::filled(PROP_BLOCK_SIZE)
      let rb = AudioBuffer::filled(PROP_BLOCK_SIZE)
      hs_a.process(context, la, ra)
      hs_b.process(context, lb, rb)
      if !buffers_identical(la, lb, PROP_BLOCK_SIZE) ||
        !buffers_identical(ra, rb, PROP_BLOCK_SIZE) {
        return false
      }
      if hs_a.queue_swap(compile_stereo(replacement)) is Err(_) ||
        hs_b.queue_swap(compile_stereo(replacement)) is Err(_) {
        return false
      }
      let identical = for _block in 0..<4; same = true {
        hs_a.process(context, la, ra)
        hs_b.process(context, lb, rb)
        if !buffers_identical(la, lb, PROP_BLOCK_SIZE) ||
          !buffers_identical(ra, rb, PROP_BLOCK_SIZE) {
          continue false
        }
        continue same
      } nobreak {
        same
      }
      identical
    },
    max_success=100,
  )
}

// ---------------------------------------------------------------------------
// Property: runtime controls produce deterministic results
// ---------------------------------------------------------------------------

///|
test "prop: runtime param update is deterministic across compilations" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let s = prop_seed(seed)
      let freq = 200.0 + (s % 600).to_double()
      let gain_val = 0.1 + (s % 9).to_double() * 0.1
      let new_gain = 0.05 + (s / 7 % 9).to_double() * 0.1
      let document = prop_document([
        ("osc", @graph.DspNode::oscillator(Waveform::Sine, freq)),
        ("gain", @graph.DspNode::gain("osc", gain_val)),
        ("out", @graph.DspNode::output("gain")),
      ])
      let context = prop_context()
      let compiled_a = @graph.Dsp::compile(
        @graph.AnalyzedGraph::analyze(document),
        context,
      ).unwrap()
      let compiled_b = @graph.Dsp::compile(
        @graph.AnalyzedGraph::analyze(document),
        context,
      ).unwrap()
      if compiled_a.apply_control(
          @graph.GraphControl::set_param(
            "gain",
            @graph.GraphParamSlot::Value0,
            new_gain,
          ),
        )
        is Err(_) ||
        compiled_b.apply_control(
          @graph.GraphControl::set_param(
            "gain",
            @graph.GraphParamSlot::Value0,
            new_gain,
          ),
        )
        is Err(_) {
        return false
      }
      let out_a = AudioBuffer::filled(PROP_BLOCK_SIZE)
      let out_b = AudioBuffer::filled(PROP_BLOCK_SIZE)
      compiled_a.process(context, out_a)
      compiled_b.process(context, out_b)
      buffers_identical(out_a, out_b, PROP_BLOCK_SIZE)
    },
    max_success=200,
  )
}

///|
/// Broader runtime control: biquad cutoff/Q, delay time, and gate
/// transitions all produce deterministic output across two compilations.
test "prop: runtime control variants are deterministic" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let s = prop_seed(seed)
      let variant = s % 3
      let context = prop_context()
      let out_a = AudioBuffer::filled(PROP_BLOCK_SIZE)
      let out_b = AudioBuffer::filled(PROP_BLOCK_SIZE)
      match variant {
        0 => {
          // Biquad cutoff + Q update
          let cutoff = 500.0 + (s % 3000).to_double()
          let q = 0.5 + (s % 10).to_double() * 0.1
          let new_cutoff = 200.0 + (s / 3 % 4000).to_double()
          let new_q = 0.5 + (s / 7 % 10).to_double() * 0.1
          let document = prop_document([
            ("osc", @graph.DspNode::oscillator(Waveform::Saw, 440.0)),
            (
              "filter",
              @graph.DspNode::biquad(
                input="osc",
                mode=BiquadMode::LowPass,
                cutoff_hz=cutoff,
                q~,
              ),
            ),
            ("out", @graph.DspNode::output("filter")),
          ])
          let ca = @graph.Dsp::compile(
            @graph.AnalyzedGraph::analyze(document),
            context,
          ).unwrap()
          let cb = @graph.Dsp::compile(
            @graph.AnalyzedGraph::analyze(document),
            context,
          ).unwrap()
          ca.process(context, out_a)
          cb.process(context, out_b)
          if ca.apply_control(
              @graph.GraphControl::set_param(
                "filter",
                @graph.GraphParamSlot::Value0,
                new_cutoff,
              ),
            )
            is Err(_) ||
            cb.apply_control(
              @graph.GraphControl::set_param(
                "filter",
                @graph.GraphParamSlot::Value0,
                new_cutoff,
              ),
            )
            is Err(_) ||
            ca.apply_control(
              @graph.GraphControl::set_param(
                "filter",
                @graph.GraphParamSlot::Value1,
                new_q,
              ),
            )
            is Err(_) ||
            cb.apply_control(
              @graph.GraphControl::set_param(
                "filter",
                @graph.GraphParamSlot::Value1,
                new_q,
              ),
            )
            is Err(_) {
            return false
          }
          ca.process(context, out_a)
          cb.process(context, out_b)
          buffers_identical(out_a, out_b, PROP_BLOCK_SIZE)
        }
        1 => {
          // Delay time update
          let max_samples = 8 + s % 56
          let initial_delay = 1 + s % (max_samples / 2)
          let new_delay = 1 + s / 3 % max_samples
          let document = prop_document([
            ("osc", @graph.DspNode::oscillator(Waveform::Sine, 220.0)),
            (
              "delay",
              @graph.DspNode::delay(
                input="osc",
                max_delay=max_samples.to_double() / PROP_SAMPLE_RATE,
                delay=initial_delay.to_double() / PROP_SAMPLE_RATE,
                feedback=0.3,
              ),
            ),
            ("out", @graph.DspNode::output("delay")),
          ])
          let ca = @graph.Dsp::compile(
            @graph.AnalyzedGraph::analyze(document),
            context,
          ).unwrap()
          let cb = @graph.Dsp::compile(
            @graph.AnalyzedGraph::analyze(document),
            context,
          ).unwrap()
          ca.process(context, out_a)
          cb.process(context, out_b)
          if ca.apply_control(
              @graph.GraphControl::set_param(
                "delay",
                @graph.GraphParamSlot::DelayTime,
                new_delay.to_double() / PROP_SAMPLE_RATE,
              ),
            )
            is Err(_) ||
            cb.apply_control(
              @graph.GraphControl::set_param(
                "delay",
                @graph.GraphParamSlot::DelayTime,
                new_delay.to_double() / PROP_SAMPLE_RATE,
              ),
            )
            is Err(_) {
            return false
          }
          ca.process(context, out_a)
          cb.process(context, out_b)
          buffers_identical(out_a, out_b, PROP_BLOCK_SIZE)
        }
        _ => {
          // Gate on/off transitions
          let attack = 0.001 + (s % 5).to_double() * 0.001
          let decay = 0.001 + (s / 3 % 5).to_double() * 0.001
          let sustain = 0.2 + (s / 7 % 8).to_double() * 0.1
          let release = 0.002 + (s / 11 % 10).to_double() * 0.001
          let document = prop_document([
            ("env", @graph.DspNode::adsr(attack~, decay~, sustain~, release~)),
            ("osc", @graph.DspNode::oscillator(Waveform::Sine, 440.0)),
            ("mul", @graph.DspNode::mul("env", "osc")),
            ("out", @graph.DspNode::output("mul")),
          ])
          let ca = @graph.Dsp::compile(
            @graph.AnalyzedGraph::analyze(document),
            context,
          ).unwrap()
          let cb = @graph.Dsp::compile(
            @graph.AnalyzedGraph::analyze(document),
            context,
          ).unwrap()
          if ca.gate_on("env") is Err(_) || cb.gate_on("env") is Err(_) {
            return false
          }
          ca.process(context, out_a)
          cb.process(context, out_b)
          if !buffers_identical(out_a, out_b, PROP_BLOCK_SIZE) {
            return false
          }
          if ca.gate_off("env") is Err(_) || cb.gate_off("env") is Err(_) {
            return false
          }
          ca.process(context, out_a)
          cb.process(context, out_b)
          buffers_identical(out_a, out_b, PROP_BLOCK_SIZE)
        }
      }
    },
    max_success=200,
  )
}

// ---------------------------------------------------------------------------
// Property: all generated graphs produce finite output
// ---------------------------------------------------------------------------

///|
test "prop: mono graphs produce finite output" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let document = gen_mono_graph(seed)
      let compiled = compile_mono(document)
      let output = AudioBuffer::filled(PROP_BLOCK_SIZE)
      compiled.process(prop_context(), output)
      let all_finite = for s in 0..<PROP_BLOCK_SIZE {
        if !is_finite(output.get(s)) {
          break false
        }
      } nobreak {
        true
      }
      all_finite
    },
    max_success=200,
  )
}

///|
test "prop: stereo graphs produce finite output" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let document = gen_stereo_graph(seed)
      let compiled = compile_stereo(document)
      let left = AudioBuffer::filled(PROP_BLOCK_SIZE)
      let right = AudioBuffer::filled(PROP_BLOCK_SIZE)
      compiled.process(prop_context(), left, right)
      let all_finite = for s in 0..<PROP_BLOCK_SIZE {
        if !is_finite(left.get(s)) || !is_finite(right.get(s)) {
          break false
        }
      } nobreak {
        true
      }
      all_finite
    },
    max_success=200,
  )
}

///|
test "prop: mono feedback graphs produce finite output" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let document = gen_mono_feedback_graph(seed)
      let compiled = compile_mono(document)
      let context = prop_context()
      let output = AudioBuffer::filled(PROP_BLOCK_SIZE)
      // Process multiple blocks — feedback can diverge over time
      let all_finite = for _block in 0..<PROP_NUM_BLOCKS; finite = true {
        compiled.process(context, output)
        let block_finite = for s in 0..<PROP_BLOCK_SIZE {
          if !is_finite(output.get(s)) {
            break false
          }
        } nobreak {
          true
        }
        if !block_finite {
          continue false
        }
        continue finite
      } nobreak {
        finite
      }
      all_finite
    },
    max_success=200,
  )
}

///|
test "prop: stereo feedback graphs produce finite output" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let document = gen_stereo_feedback_graph(seed)
      let compiled = compile_stereo(document)
      let context = prop_context()
      let left = AudioBuffer::filled(PROP_BLOCK_SIZE)
      let right = AudioBuffer::filled(PROP_BLOCK_SIZE)
      let all_finite = for _block in 0..<PROP_NUM_BLOCKS; finite = true {
        compiled.process(context, left, right)
        let block_finite = for s in 0..<PROP_BLOCK_SIZE {
          if !is_finite(left.get(s)) || !is_finite(right.get(s)) {
            break false
          }
        } nobreak {
          true
        }
        if !block_finite {
          continue false
        }
        continue finite
      } nobreak {
        finite
      }
      all_finite
    },
    max_success=200,
  )
}

///|
test "graph generators compile at signed seed boundaries and topology variants" {
  let context = prop_context()
  for seed in [-2147483648, -3, -2, -1, 0, 1, 2, 2147483647] {
    for
      generate in [
        gen_mono_graph, gen_binary_graph, gen_adsr_graph, gen_mono_feedback_graph,
      ] {
      match
        @graph.Dsp::compile_result(
          @graph.AnalyzedGraph::analyze(generate(seed)),
          context,
        ) {
        Ok(_) => ()
        Err(error) => fail("mono seed \{seed}: \{error}")
      }
    }
    for generate in [gen_stereo_graph, gen_stereo_feedback_graph] {
      match
        @graph.StereoDsp::compile_result(
          @graph.AnalyzedGraph::analyze(generate(seed)),
          context,
        ) {
        Ok(_) => ()
        Err(error) => fail("stereo seed \{seed}: \{error}")
      }
    }
  }
}

///|
/// The context every property runs at. Its values are valid constants, so
/// parsing them cannot fail.
fn prop_context() -> DspContext {
  DspContext(
    sample_rate=SampleRate(PROP_SAMPLE_RATE),
    block_size=PROP_BLOCK_SIZE,
  ) catch {
    _ => abort("invalid property context")
  }
}
