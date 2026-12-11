// Microbenchmarks for voice-pool template preparation and note starts.
//
// What we measure
// ---------------
// 1. `set_template`  — compiles every slot's graph for the new template.
// 2. `note_on`       — a steal of a prepared voice (max_voices=1 keeps slot
//    stealing stable across iterations), which resets the slot's graph.
// 3. `voicepool_new` — full constructor (validation plus max_voices=32
//    compiled slots), the user-perceptible cost of first authoring.
//
// Default `moon bench` runs wasm-gc (browser AudioWorklet deployment
// path). The compile path is allocation-heavy (`graph/graph_compile.mbt`
// and `dsp/delay.mbt` allocate fresh buffers per call), so a wasm-gc
// number does not automatically generalize across targets. Verified
// 2026-05-19 that `moon bench --target native` (C-native deployment
// for future CLAP plugin) reports the same ratio and 25-30% lower
// absolute cost — no RC-overhead blowup. If a JS-target deployment
// is added, re-measure there before extending any "defer" conclusion.

///|
const BENCH_SAMPLE_RATE : Double = 48000.0

///|
const BENCH_BLOCK_SIZE : Int32 = 128

///|
/// Minimal wired-ADSR voice (4 nodes). Exercises the ungated-envelope check
/// in the well-formed path; matches the smallest real voice in production.
fn bench_minimal_voice_patch() -> @graph.Patch[@control.Control] raise @graph.PatchError {
  @graph.Patch::build(p => {
    let osc = p.oscillator(p.constant(440.0), waveform=Sine)
    let env = p.adsr(
      attack=0.005,
      decay=0.01,
      sustain=0.6,
      release=0.05,
      gate=p.gate(@control.Control::Gate),
    )
    osc * env
  })
}

///|
/// FM voice (11 nodes). Genuine FM: a modulator oscillator (whose
/// frequency is supplied by an upstream constant) is scaled by an FM
/// depth gain and mixed into the carrier's frequency input.
fn bench_fm_voice_patch() -> @graph.Patch[@control.Control] raise @graph.PatchError {
  @graph.Patch::build(p => {
    let mod_osc = p.oscillator(p.constant(5.0), waveform=Sine)
    let fm_depth = mod_osc.gain(200.0)
    let carrier_freq = p.constant(220.0) + fm_depth
    let carrier = p.oscillator(carrier_freq, waveform=Saw)
    let env = p.adsr(
      attack=0.005,
      decay=0.01,
      sustain=0.6,
      release=0.05,
      gate=p.gate(@control.Control::Gate),
    )
    (carrier * env).biquad(mode=LowPass, cutoff_hz=1200.0, q=0.707).gain(0.7)
  })
}

///|
/// Full voice (10 nodes): osc + noise → ADSR → filter → gain → delay → output.
/// Largest realistic voice topology; the longest compile is the upper bound
/// on the cost we're worried about.
fn bench_full_voice_patch() -> @graph.Patch[@control.Control] raise @graph.PatchError {
  @graph.Patch::build(p => {
    let osc = p.oscillator(p.constant(220.0), waveform=Saw)
    let noise = p.noise(seed=42U).gain(0.2)
    let mix = osc + noise
    let env = p.adsr(
      attack=0.005,
      decay=0.01,
      sustain=0.6,
      release=0.05,
      gate=p.gate(@control.Control::Gate),
    )
    (mix * env)
    .biquad(mode=LowPass, cutoff_hz=1200.0, q=0.707)
    .gain(0.7)
    .delay(max_delay=0.1, delay=0.05, feedback=0.3)
  })
}

// ---- Validation tests ----
// WHY: a failed .unwrap() inside a bench closure aborts with no diagnostic.
// These guard the fixtures so a broken topology is caught with a clear
// assertion before the benchmark runner sees it.

///|
test "bench voice: minimal_voice template compiles + pool accepts" {
  let ctx = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(BENCH_SAMPLE_RATE),
    block_size=BENCH_BLOCK_SIZE,
  )
  let template = bench_minimal_voice_patch()
  ignore(@graph.PatchRuntime(template, ctx))
  ignore(VoicePool(template, ctx))
}

///|
test "bench voice: fm_voice template compiles + pool accepts" {
  let ctx = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(BENCH_SAMPLE_RATE),
    block_size=BENCH_BLOCK_SIZE,
  )
  let template = bench_fm_voice_patch()
  ignore(@graph.PatchRuntime(template, ctx))
  ignore(VoicePool(template, ctx))
}

///|
test "bench voice: full_voice template compiles + pool accepts" {
  let ctx = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(BENCH_SAMPLE_RATE),
    block_size=BENCH_BLOCK_SIZE,
  )
  let template = bench_full_voice_patch()
  ignore(@graph.PatchRuntime(template, ctx))
  ignore(VoicePool(template, ctx))
}

// ---- set_template (compiles every voice's graph) ----
// WHY: at iteration time the pool already exists and its slots are
// allocated, so the work is one `PatchRuntime::compile` per voice (32 by default)
// plus the slots' adoption of the new graphs.

///|
test "bench/voice/set_template" (b : @bench.T) {
  let ctx = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(BENCH_SAMPLE_RATE),
    block_size=BENCH_BLOCK_SIZE,
  )
  let minimal = bench_minimal_voice_patch()
  let fm = bench_fm_voice_patch()
  let full = bench_full_voice_patch()
  let pool_min = VoicePool(minimal, ctx)
  let pool_fm = VoicePool(fm, ctx)
  let pool_full = VoicePool(full, ctx)
  b.bench(name="minimal_voice", fn() {
    try! pool_min.set_patch(minimal)
    b.keep(pool_min)
  })
  b.bench(name="fm_voice", fn() {
    try! pool_fm.set_patch(fm)
    b.keep(pool_fm)
  })
  b.bench(name="full_voice", fn() {
    try! pool_full.set_patch(full)
    b.keep(pool_full)
  })
}

// ---- note_on (a steal of a prepared voice) ----
// WHY max_voices=1: every iter steals slot 0 and resets its prepared graph.
// This keeps `find_slot` cost constant and bounded, isolating the reset as
// the dominant per-call work.
// WHY no controls: no binding is written, so we measure the reset alone.

///|
test "bench/voice/note_on" (b : @bench.T) {
  let ctx = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(BENCH_SAMPLE_RATE),
    block_size=BENCH_BLOCK_SIZE,
  )
  let minimal = bench_minimal_voice_patch()
  let fm = bench_fm_voice_patch()
  let full = bench_full_voice_patch()
  let pool_min = VoicePool(minimal, ctx, max_voices=1)
  let pool_fm = VoicePool(fm, ctx, max_voices=1)
  let pool_full = VoicePool(full, ctx, max_voices=1)
  let empty : Map[@control.Control, Double] = Map([])
  let start = StartedNote()
  b.bench(name="minimal_voice", fn() {
    b.keep(pool_min.note_on(empty, into=start))
  })
  b.bench(name="fm_voice", fn() { b.keep(pool_fm.note_on(empty, into=start)) })
  b.bench(name="full_voice", fn() {
    b.keep(pool_full.note_on(empty, into=start))
  })
}

// ---- voicepool_new (constructor cost, post-analyze) ----
// WHY: measures validate + 32 × VoiceSlot (each allocates a one-buffer
// outputs array of block_size doubles). `Patch::build` is
// hoisted OUT of the bench closure because real authoring re-uses one
// analyzed template across many pool constructions; the bench therefore
// reports the steady-state per-call cost, not first-edit cost from raw
// authoring nodes. If `set_template` and `voicepool_new` differ by
// roughly the slot-allocation constant across all fixtures, that confirms
// the compile is what dominates `set_template`.

///|
test "bench/voice/voicepool_new" (b : @bench.T) {
  let ctx = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(BENCH_SAMPLE_RATE),
    block_size=BENCH_BLOCK_SIZE,
  )
  let minimal = bench_minimal_voice_patch()
  let fm = bench_fm_voice_patch()
  let full = bench_full_voice_patch()
  b.bench(name="minimal_voice", fn() {
    let pool = try! VoicePool(minimal, ctx)
    b.keep(pool)
  })
  b.bench(name="fm_voice", fn() {
    let pool = try! VoicePool(fm, ctx)
    b.keep(pool)
  })
  b.bench(name="full_voice", fn() {
    let pool = try! VoicePool(full, ctx)
    b.keep(pool)
  })
}
