///|
const BENCH_SAMPLE_RATE : Double = 48000.0

///|
/// WHY three sizes: 64 stresses per-block overhead, 128 is the production
/// AudioWorklet quantum, 256 is common for higher-latency backends.
let bench_block_sizes : FixedArray[Int32] = [64, 128, 256]

///|
/// Passthrough: constant → output (2 nodes).
fn build_bench_passthrough() -> Patch[Unit] raise {
  Patch::build(p => p.constant(0.5))
}

///|
/// Pre-fix optimized shape for a constant-fed runtime control: the derived
/// scalar was emitted directly through Output.
fn build_bench_folded_control_equivalent() -> Patch[Unit] raise {
  Patch::build(p => p.constant(5.0))
}

///|
/// Corrected shape retaining the authored Gain runtime-control identity.
fn build_bench_retained_gain() -> Patch[Unit] raise {
  Patch::build(p => p.constant(10.0).gain(0.5))
}

///|
/// Corrected shape retaining the authored Clip runtime-control identity.
fn build_bench_retained_clip() -> Patch[Unit] raise {
  Patch::build(p => p.constant(10.0).clip(5.0))
}

///|
/// Minimal voice: osc → gain → output (~4 nodes).
fn build_bench_minimal_voice() -> Patch[Unit] raise {
  Patch::build(p => p.oscillator(p.constant(440.0), waveform=Saw).gain(0.5))
}

///|
/// FM voice: LFO → range → carrier → LPF → gain → output.
fn build_bench_fm_voice() -> Patch[Unit] raise {
  Patch::build(p => {
    let lfo = p.oscillator(p.constant(2.0), waveform=Sine)
    let freq = lfo.map_bipolar(min=200.0, max=400.0)
    p.oscillator(freq, waveform=Sine).lowpass(cutoff_hz=800.0, q=1.0).gain(0.3)
  })
}

///|
/// Full voice: osc + noise → ADSR → filter → gain → delay → clip → output.
fn build_bench_full_voice() -> Patch[Unit] raise {
  Patch::build(p => {
    let osc = p.oscillator(p.constant(220.0), waveform=Saw)
    let noise = p.noise(seed=42U).gain(0.2)
    let env = p.adsr(attack=0.005, decay=0.01, sustain=0.6, release=0.05)
    ((osc + noise) * env)
    .lowpass(cutoff_hz=1200.0, q=0.707)
    .gain(0.7)
    .delay(max_delay_s=0.1, delay_s=0.05, feedback=0.3)
    .clip(0.9)
  })
}

///|
/// Feedback voice: osc → filter → mix(filter, fb) → delay → gain → output.
fn build_bench_feedback_voice() -> Patch[Unit] raise {
  Patch::build(p => {
    let osc = p.oscillator(p.constant(440.0), waveform=Saw)
    let filter = osc.lowpass(cutoff_hz=1000.0, q=0.707)
    p.feedback(fb => {
      (filter + fb).delay(max_delay_s=0.1, delay_s=0.05, feedback=0.0).gain(0.5)
    })
  })
}

///|
/// Stereo chain: full voice → pan → stereo filter → stereo delay →
/// stereo gain → stereo clip → stereo output.
fn build_bench_stereo_chain() -> Patch[Unit] raise {
  Patch::build_stereo(p => {
    let osc = p.oscillator(p.constant(220.0), waveform=Saw)
    let noise = p.noise(seed=42U).gain(0.2)
    let env = p.adsr(attack=0.005, decay=0.01, sustain=0.6, release=0.05)
    ((osc + noise) * env)
    .lowpass(cutoff_hz=1200.0, q=0.707)
    .gain(0.7)
    .pan(0.0)
    .lowpass(cutoff_hz=2000.0, q=0.707)
    .delay(max_delay_s=0.1, delay_s=0.05, feedback=0.3)
    .gain(0.8)
    .clip(0.9)
  })
}

// ---- Validation tests ----

///|
test "bench graph: passthrough compiles" {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  let compiled = PatchRuntime(build_bench_passthrough(), ctx)
  ignore(compiled)
}

///|
test "bench graph: runtime-control fold-barrier A/B shapes are equivalent" {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  let shapes = [
    build_bench_folded_control_equivalent(),
    build_bench_retained_gain(),
    build_bench_retained_clip(),
  ]
  for patch in shapes {
    let compiled = PatchRuntime(patch, ctx)
    compiled.process()
    @debug.assert_eq(compiled.output().left()[0], 5.0)
  }
}

///|
test "bench graph: minimal voice compiles" {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  let compiled = PatchRuntime(build_bench_minimal_voice(), ctx)
  ignore(compiled)
}

///|
test "bench graph: fm voice compiles" {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  let compiled = PatchRuntime(build_bench_fm_voice(), ctx)
  ignore(compiled)
}

///|
test "bench graph: full voice compiles" {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  let compiled = PatchRuntime(build_bench_full_voice(), ctx)
  ignore(compiled)
}

///|
test "bench graph: feedback voice compiles" {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  let compiled = PatchRuntime(build_bench_feedback_voice(), ctx)
  ignore(compiled)
}

///|
test "bench graph: stereo chain compiles" {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  let compiled = PatchRuntime(build_bench_stereo_chain(), ctx)
  ignore(compiled)
}

///|
test "bench graph: stereo chain hotswap compiles" {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  let patch = build_bench_stereo_chain()
  let hs = PatchRuntime(patch, ctx)
  hs.process()
}

// ---- Process benchmarks ----

///|
test "bench/process/runtime_control_fold_barrier_ab" (b : @bench.T) {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  let folded = PatchRuntime(build_bench_folded_control_equivalent(), ctx)
  let retained_gain = PatchRuntime(build_bench_retained_gain(), ctx)
  let retained_clip = PatchRuntime(build_bench_retained_clip(), ctx)
  b.bench(name="folded_equivalent/128", fn() {
    folded.process()
    b.keep(folded.output().left())
  })
  b.bench(name="retained_gain/128", fn() {
    retained_gain.process()
    b.keep(retained_gain.output().left())
  })
  b.bench(name="retained_clip/128", fn() {
    retained_clip.process()
    b.keep(retained_clip.output().left())
  })
}

///|
test "bench/process/passthrough" (b : @bench.T) {
  let patch = build_bench_passthrough()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled = PatchRuntime(patch, ctx)
    b.bench(name="passthrough/\{block_size}", fn() {
      compiled.process()
      b.keep(compiled)
    })
  }
}

///|
test "bench/process/minimal_voice" (b : @bench.T) {
  let patch = build_bench_minimal_voice()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled = PatchRuntime(patch, ctx)
    b.bench(name="minimal_voice/\{block_size}", fn() {
      compiled.process()
      b.keep(compiled)
    })
  }
}

///|
test "bench/process/fm_voice" (b : @bench.T) {
  let patch = build_bench_fm_voice()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled = PatchRuntime(patch, ctx)
    b.bench(name="fm_voice/\{block_size}", fn() {
      compiled.process()
      b.keep(compiled)
    })
  }
}

///|
test "bench/process/full_voice" (b : @bench.T) {
  let patch = build_bench_full_voice()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled = PatchRuntime(patch, ctx)
    b.bench(name="full_voice/\{block_size}", fn() {
      compiled.process()
      b.keep(compiled)
    })
  }
}

///|
test "bench/process/feedback_voice" (b : @bench.T) {
  let patch = build_bench_feedback_voice()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled = PatchRuntime(patch, ctx)
    b.bench(name="feedback_voice/\{block_size}", fn() {
      compiled.process()
      b.keep(compiled)
    })
  }
}

///|
test "bench/process/stereo_chain" (b : @bench.T) {
  let patch = build_bench_stereo_chain()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled = PatchRuntime(patch, ctx)
    b.bench(name="stereo_chain/\{block_size}", fn() {
      compiled.process()
      b.keep(compiled)
      b.keep(compiled.output().right())
    })
  }
}

///|
test "bench/compile/passthrough" (b : @bench.T) {
  let patch = build_bench_passthrough()
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  b.bench(name="passthrough", fn() {
    let compiled = try! PatchRuntime(patch, ctx)
    b.keep(compiled)
  })
}

///|
test "bench/compile/minimal_voice" (b : @bench.T) {
  let patch = build_bench_minimal_voice()
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  b.bench(name="minimal_voice", fn() {
    let compiled = try! PatchRuntime(patch, ctx)
    b.keep(compiled)
  })
}

///|
test "bench/compile/fm_voice" (b : @bench.T) {
  let patch = build_bench_fm_voice()
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  b.bench(name="fm_voice", fn() {
    let compiled = try! PatchRuntime(patch, ctx)
    b.keep(compiled)
  })
}

///|
test "bench/compile/full_voice" (b : @bench.T) {
  let patch = build_bench_full_voice()
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  b.bench(name="full_voice", fn() {
    let compiled = try! PatchRuntime(patch, ctx)
    b.keep(compiled)
  })
}

///|
test "bench/compile/feedback_voice" (b : @bench.T) {
  let patch = build_bench_feedback_voice()
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  b.bench(name="feedback_voice", fn() {
    let compiled = try! PatchRuntime(patch, ctx)
    b.keep(compiled)
  })
}

///|
test "bench/compile/stereo_chain" (b : @bench.T) {
  let patch = build_bench_stereo_chain()
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  b.bench(name="stereo_chain", fn() {
    let compiled = try! PatchRuntime(patch, ctx)
    b.keep(compiled)
  })
}

///|
fn build_bench_minimal_voice_alt() -> Patch[Unit] raise {
  Patch::build(p => p.oscillator(p.constant(880.0), waveform=Sine).gain(0.3))
}

///|
fn build_bench_stereo_chain_alt() -> Patch[Unit] raise {
  Patch::build_stereo(p => {
    p.oscillator(p.constant(330.0), waveform=Sine).gain(0.5).pan(0.3).gain(0.7)
  })
}

// ---- Hot-swap benchmarks ----

///|
test "bench/hotswap/minimal_voice" (b : @bench.T) {
  let patch_a = build_bench_minimal_voice()
  let patch_b = build_bench_minimal_voice_alt()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let hs = PatchRuntime(patch_a, ctx)
    let use_b = Ref(true)
    b.bench(name="minimal_voice/\{block_size}", fn() {
      let next = if use_b.val { patch_b } else { patch_a }
      use_b.val = !use_b.val
      try! hs.swap(next, crossfade_samples=block_size)
      hs.process()
      b.keep(hs)
    })
  }
}

///|
test "bench/hotswap/fm_voice" (b : @bench.T) {
  let patch_a = build_bench_fm_voice()
  let patch_b = build_bench_minimal_voice()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let hs = PatchRuntime(patch_a, ctx)
    let use_b = Ref(true)
    b.bench(name="fm_voice/\{block_size}", fn() {
      let next = if use_b.val { patch_b } else { patch_a }
      use_b.val = !use_b.val
      try! hs.swap(next, crossfade_samples=block_size)
      hs.process()
      b.keep(hs)
    })
  }
}

///|
test "bench/hotswap/full_voice" (b : @bench.T) {
  let patch_a = build_bench_full_voice()
  let patch_b = build_bench_fm_voice()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let hs = PatchRuntime(patch_a, ctx)
    let use_b = Ref(true)
    b.bench(name="full_voice/\{block_size}", fn() {
      let next = if use_b.val { patch_b } else { patch_a }
      use_b.val = !use_b.val
      try! hs.swap(next, crossfade_samples=block_size)
      hs.process()
      b.keep(hs)
    })
  }
}

///|
test "bench/hotswap/stereo_chain" (b : @bench.T) {
  let patch_a = build_bench_stereo_chain()
  let patch_b = build_bench_stereo_chain_alt()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let hs = PatchRuntime(patch_a, ctx)
    let use_b = Ref(true)
    b.bench(name="stereo_chain/\{block_size}", fn() {
      let next = if use_b.val { patch_b } else { patch_a }
      use_b.val = !use_b.val
      try! hs.swap(next, crossfade_samples=block_size)
      hs.process()
      b.keep(hs)
      b.keep(hs.output().right())
    })
  }
}

///|
/// Two operators whose carrier reads the modulator's scaled output as its
/// phase offset when `modulated`, and ignores it otherwise.
fn build_bench_two_operator(modulated : Bool) -> Patch[Unit] raise {
  Patch::build(p => {
    let mod_osc = p.oscillator(p.constant(660.0), waveform=Sine)
    let index = mod_osc.gain(0.3)
    let car = if modulated {
      p.oscillator(p.constant(220.0), waveform=Sine, phase=index)
    } else {
      p.oscillator(p.constant(220.0), waveform=Sine)
    }
    car + index
  })
}

///|
/// One operator modulating its own phase through a feedback edge.
fn build_bench_self_modulated() -> Patch[Unit] raise {
  Patch::build(p => {
    p.feedback(fb => {
      p.oscillator(p.constant(220.0), waveform=Sine, phase=fb.gain(0.7))
    })
  })
}

///|
test "bench/process/phase_modulation" (b : @bench.T) {
  let shapes = [
    ("two_operators_unmodulated", build_bench_two_operator(false)),
    ("two_operators_modulated", build_bench_two_operator(true)),
    ("self_modulated", build_bench_self_modulated()),
  ]
  for shape in shapes {
    let (name, patch) = shape
    for block_size in bench_block_sizes {
      let ctx = DspContext(
        sample_rate=SampleRate(BENCH_SAMPLE_RATE),
        block_size~,
      )
      let compiled = PatchRuntime(patch, ctx)
      b.bench(name="\{name}/\{block_size}", fn() {
        compiled.process()
        b.keep(compiled)
      })
    }
  }
}
