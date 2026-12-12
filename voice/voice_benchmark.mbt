// Microbenchmarks for voice-pool patch preparation and note starts.
//
// What we measure
// ---------------
// 1. `set_template`  — compiles every slot's graph for the new patch.
// 2. `note_on`       — a steal of a prepared voice (max_voices=1 keeps slot
//    stealing stable across iterations), which resets the slot's graph.
// 3. `voicepool_new` — full constructor (validation plus max_voices=32
//    compiled slots), the user-perceptible cost of first authoring.

///|
#derive(Eq, Hash)
priv enum BenchGateKey {
  Gate
}

///|
const BENCH_SAMPLE_RATE : Double = 48000.0

///|
const BENCH_BLOCK_SIZE : Int32 = 128

///|
/// Minimal wired-ADSR voice (4 nodes). Exercises the ungated-envelope check
/// in the well-formed path; matches the smallest real voice in production.
fn bench_minimal_voice_patch() -> @graph.Patch[BenchGateKey] raise @graph.PatchError {
  @graph.Patch::build(p => {
    let osc = p.oscillator(p.constant(440.0), waveform=Sine)
    let env = p.adsr(
      attack=0.005,
      decay=0.01,
      sustain=0.6,
      release=0.05,
      gate=p.gate(BenchGateKey::Gate),
    )
    osc * env
  })
}

///|
/// FM voice (11 nodes). Genuine FM: a modulator oscillator (whose
/// frequency is supplied by an upstream constant) is scaled by an FM
/// depth gain and mixed into the carrier's frequency input.
fn bench_fm_voice_patch() -> @graph.Patch[BenchGateKey] raise @graph.PatchError {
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
      gate=p.gate(BenchGateKey::Gate),
    )
    (carrier * env).biquad(mode=LowPass, cutoff_hz=1200.0, q=0.707).gain(0.7)
  })
}

///|
/// Full voice (10 nodes): osc + noise → ADSR → filter → gain → delay → output.
/// Largest realistic voice topology; the longest compile is the upper bound
/// on the cost we're worried about.
fn bench_full_voice_patch() -> @graph.Patch[BenchGateKey] raise @graph.PatchError {
  @graph.Patch::build(p => {
    let osc = p.oscillator(p.constant(220.0), waveform=Saw)
    let noise = p.noise(seed=42U).gain(0.2)
    let mix = osc + noise
    let env = p.adsr(
      attack=0.005,
      decay=0.01,
      sustain=0.6,
      release=0.05,
      gate=p.gate(BenchGateKey::Gate),
    )
    (mix * env)
    .biquad(mode=LowPass, cutoff_hz=1200.0, q=0.707)
    .gain(0.7)
    .delay(max_delay_s=0.1, delay_s=0.05, feedback=0.3)
  })
}

///|
test "bench voice: minimal_voice template compiles + pool accepts" {
  let ctx = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(BENCH_SAMPLE_RATE),
    block_size=BENCH_BLOCK_SIZE,
  )
  let template = bench_minimal_voice_patch()
  ignore(@graph.PatchRuntime(template, ctx))
  ignore(VoicePool(template, ctx, gate_key=Gate))
}

///|
test "bench voice: fm_voice template compiles + pool accepts" {
  let ctx = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(BENCH_SAMPLE_RATE),
    block_size=BENCH_BLOCK_SIZE,
  )
  let template = bench_fm_voice_patch()
  ignore(@graph.PatchRuntime(template, ctx))
  ignore(VoicePool(template, ctx, gate_key=Gate))
}

///|
test "bench voice: full_voice template compiles + pool accepts" {
  let ctx = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(BENCH_SAMPLE_RATE),
    block_size=BENCH_BLOCK_SIZE,
  )
  let template = bench_full_voice_patch()
  ignore(@graph.PatchRuntime(template, ctx))
  ignore(VoicePool(template, ctx, gate_key=Gate))
}

///|
test "bench/voice/set_template" (b : @bench.T) {
  let ctx = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(BENCH_SAMPLE_RATE),
    block_size=BENCH_BLOCK_SIZE,
  )
  let minimal = bench_minimal_voice_patch()
  let fm = bench_fm_voice_patch()
  let full = bench_full_voice_patch()
  let pool_min = VoicePool(minimal, ctx, gate_key=Gate)
  let pool_fm = VoicePool(fm, ctx, gate_key=Gate)
  let pool_full = VoicePool(full, ctx, gate_key=Gate)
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

///|
test "bench/voice/note_on" (b : @bench.T) {
  let ctx = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(BENCH_SAMPLE_RATE),
    block_size=BENCH_BLOCK_SIZE,
  )
  let minimal = bench_minimal_voice_patch()
  let fm = bench_fm_voice_patch()
  let full = bench_full_voice_patch()
  let pool_min = VoicePool(minimal, ctx, max_voices=1, gate_key=Gate)
  let pool_fm = VoicePool(fm, ctx, max_voices=1, gate_key=Gate)
  let pool_full = VoicePool(full, ctx, max_voices=1, gate_key=Gate)
  let empty : Map[BenchGateKey, Double] = Map([])
  b.bench(name="minimal_voice", fn() {
    b.keep(pool_min.note_on(empty, value=bench_map_value))
  })
  b.bench(name="fm_voice", fn() {
    b.keep(pool_fm.note_on(empty, value=bench_map_value))
  })
  b.bench(name="full_voice", fn() {
    b.keep(pool_full.note_on(empty, value=bench_map_value))
  })
}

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
    let pool = try! VoicePool(minimal, ctx, gate_key=Gate)
    b.keep(pool)
  })
  b.bench(name="fm_voice", fn() {
    let pool = try! VoicePool(fm, ctx, gate_key=Gate)
    b.keep(pool)
  })
  b.bench(name="full_voice", fn() {
    let pool = try! VoicePool(full, ctx, gate_key=Gate)
    b.keep(pool)
  })
}

///|
fn[K : Eq + Hash] bench_map_value(
  controls : Map[K, Double],
  key : K,
) -> ControlValue {
  match controls.get(key) {
    Some(v) => ControlValue::of(v)
    None => ControlValue::absent()
  }
}
