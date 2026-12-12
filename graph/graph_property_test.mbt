///|
/// Property-based tests for graph processing determinism.
const PROP_SAMPLE_RATE : Double = 48000.0

///|
const PROP_BLOCK_SIZE : Int32 = 128

///|
const PROP_NUM_BLOCKS : Int32 = 3

///|
fn prop_seed(seed : Int32) -> Int32 {
  if seed < 0 {
    -(seed + 1)
  } else {
    seed
  }
}

///|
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
/// Generate a valid mono graph from a seed.
fn gen_mono_graph(seed : Int32) -> @graph.Patch[Ctl] {
  let s = prop_seed(seed)
  let source_kind = s % 4
  let chain_bits = s / 5 % 16
  @graph.Patch::build(p => {
    let mut sig = match source_kind {
      0 => {
        let freq = 110.0 + (s % 880).to_double()
        p.oscillator(p.constant(freq), waveform=prop_waveform(s / 4))
      }
      1 => p.noise(seed=s.reinterpret_as_uint())
      2 => {
        let val = (s % 200).to_double() / 200.0 - 0.5
        p.param(Ctl::Param("src", Value), default=val)
      }
      _ => {
        let mod_freq = 1.0 + (s % 20).to_double()
        let carrier_wf = prop_waveform(s / 7)
        p.oscillator(p.constant(mod_freq), waveform=carrier_wf)
      }
    }
    if chain_bits % 2 >= 1 {
      let gain_val = 0.1 + (s % 9).to_double() * 0.1
      sig = sig.gain(gain_val, bind=@graph.ParamBind(Ctl::Param("gain", Gain)))
    }
    if chain_bits / 2 % 2 >= 1 {
      let threshold = 0.1 + (s % 9).to_double() * 0.1
      sig = sig.clip(
        threshold,
        bind=@graph.ParamBind(Ctl::Param("clip", Threshold)),
      )
    }
    if chain_bits / 4 % 2 >= 1 {
      let cutoff = 200.0 + (s % 4000).to_double()
      let q = 0.5 + (s % 10).to_double() * 0.1
      sig = sig.biquad(
        mode=prop_biquad_mode(s / 3),
        cutoff_hz=cutoff,
        q~,
        cutoff_bind=@graph.ParamBind(Ctl::Param("filter", Cutoff)),
        q_bind=@graph.ParamBind(Ctl::Param("filter", Q)),
      )
    }
    if chain_bits / 8 % 2 >= 1 {
      let max_samples = 4 + s % 60
      let delay_samples = 1 + s % max_samples
      let feedback = (s % 8).to_double() * 0.1
      sig = sig.delay(
        max_delay=max_samples.to_double() / PROP_SAMPLE_RATE,
        delay=delay_samples.to_double() / PROP_SAMPLE_RATE,
        feedback~,
        delay_bind=@graph.ParamBind(Ctl::Param("delay", DelayTime)),
        feedback_bind=@graph.ParamBind(Ctl::Param("delay", Feedback)),
      )
    }
    sig
  }) catch {
    error => abort("generator produced an invalid mono patch: \{error}")
  }
}

///|
/// Generate a valid stereo graph from a seed.
fn gen_stereo_graph(seed : Int32) -> @graph.Patch[Ctl] {
  let s = prop_seed(seed)
  let source_kind = s % 3
  let stereo_bits = s / 7 % 16
  @graph.Patch::build_stereo(p => {
    let mut mono = match source_kind {
      0 => {
        let freq = 110.0 + (s % 880).to_double()
        p.oscillator(p.constant(freq), waveform=prop_waveform(s / 4))
      }
      1 => p.noise(seed=s.reinterpret_as_uint())
      _ => {
        let val = (s % 200).to_double() / 200.0 - 0.5
        p.param(Ctl::Param("src", Value), default=val)
      }
    }
    if s / 3 % 2 == 0 {
      let gain_val = 0.1 + (s % 9).to_double() * 0.1
      mono = mono.gain(
        gain_val,
        bind=@graph.ParamBind(Ctl::Param("gain", Gain)),
      )
    }
    let pan_pos = ((s % 20).to_double() - 10.0) / 10.0
    let mut sig = mono.pan(
      pan_pos,
      bind=@graph.ParamBind(Ctl::Param("pan", Position)),
    )
    if stereo_bits % 2 >= 1 {
      let gain_val = 0.1 + (s % 9).to_double() * 0.1
      sig = sig.gain(
        gain_val,
        bind=@graph.ParamBind(Ctl::Param("stereo_gain", Gain)),
      )
    }
    if stereo_bits / 2 % 2 >= 1 {
      let threshold = 0.1 + (s % 9).to_double() * 0.1
      sig = sig.clip(
        threshold,
        bind=@graph.ParamBind(Ctl::Param("stereo_clip", Threshold)),
      )
    }
    if stereo_bits / 4 % 2 >= 1 {
      let cutoff = 200.0 + (s % 4000).to_double()
      let q = 0.5 + (s % 10).to_double() * 0.1
      sig = sig.biquad(
        mode=prop_biquad_mode(s / 3),
        cutoff_hz=cutoff,
        q~,
        cutoff_bind=@graph.ParamBind(Ctl::Param("stereo_filter", Cutoff)),
        q_bind=@graph.ParamBind(Ctl::Param("stereo_filter", Q)),
      )
    }
    if stereo_bits / 8 % 2 >= 1 {
      let max_samples = 4 + s % 60
      let delay_samples = 1 + s % max_samples
      let feedback = (s % 8).to_double() * 0.1
      sig = sig.delay(
        max_delay=max_samples.to_double() / PROP_SAMPLE_RATE,
        delay=delay_samples.to_double() / PROP_SAMPLE_RATE,
        feedback~,
        delay_bind=@graph.ParamBind(Ctl::Param("stereo_delay", DelayTime)),
        feedback_bind=@graph.ParamBind(Ctl::Param("stereo_delay", Feedback)),
      )
    }
    sig
  }) catch {
    error => abort("generator produced an invalid stereo patch: \{error}")
  }
}

///|
/// Generate a valid graph with two mixed sources from a seed.
fn gen_binary_graph(seed : Int32) -> @graph.Patch[Ctl] {
  let s = prop_seed(seed)
  @graph.Patch::build(p => {
    let freq_a = 110.0 + (s % 440).to_double()
    let a = p.oscillator(p.constant(freq_a), waveform=prop_waveform(s))
    let b = match s / 3 % 3 {
      0 => {
        let freq_b = 220.0 + (s % 660).to_double()
        p.oscillator(p.constant(freq_b), waveform=prop_waveform(s / 5))
      }
      1 => p.noise(seed=(s * 7).reinterpret_as_uint())
      _ => {
        let val = (s % 100).to_double() / 100.0
        p.constant(val)
      }
    }
    let mut sig = if s % 2 == 0 { a + b } else { a * b }
    if s / 11 % 2 == 0 {
      let gain_val = 0.1 + (s % 9).to_double() * 0.1
      sig = sig.gain(gain_val, bind=@graph.ParamBind(Ctl::Param("gain", Gain)))
    }
    sig
  }) catch {
    error => abort("generator produced an invalid binary patch: \{error}")
  }
}

///|
/// Generate a graph with ADSR envelope (stateful, time-varying).
fn gen_adsr_graph(seed : Int32) -> @graph.Patch[Ctl] {
  let s = prop_seed(seed)
  let attack = 0.0005 + (s % 10).to_double() * 0.0005
  let decay = 0.0005 + (s / 3 % 10).to_double() * 0.0005
  let sustain = 0.1 + (s / 7 % 9).to_double() * 0.1
  let release = 0.0005 + (s / 11 % 20).to_double() * 0.0005
  let freq = 220.0 + (s % 440).to_double()
  @graph.Patch::build(p => {
    let gate = p.gate(Ctl::Gate("env"))
    let env = p.adsr(gate~, attack~, decay~, sustain~, release~)
    let osc = p.oscillator(p.constant(freq), waveform=prop_waveform(s))
    env * osc
  }) catch {
    error => abort("generator produced an invalid adsr patch: \{error}")
  }
}

///|
/// Generate a valid mono feedback cycle graph from a seed.
fn gen_mono_feedback_graph(seed : Int32) -> @graph.Patch[Ctl] {
  let s = prop_seed(seed)
  let constant_val = 0.1 + (s % 9).to_double() * 0.1
  let feedback_gain = 0.05 + (s % 18).to_double() * 0.05
  let variant = s % 3
  @graph.Patch::build(p => {
    let c = p.constant(constant_val)
    p.feedback(fb => {
      let sum = c + fb
      let processed = match variant {
        0 => sum
        1 => {
          let cutoff = 500.0 + (s % 3000).to_double()
          let q = 0.5 + (s % 10).to_double() * 0.1
          sum.biquad(mode=prop_biquad_mode(s / 3), cutoff_hz=cutoff, q~)
        }
        _ => {
          let max_samples = 4 + s % 60
          let delay_samples = 1 + s % max_samples
          sum.delay(
            max_delay=max_samples.to_double() / PROP_SAMPLE_RATE,
            delay=delay_samples.to_double() / PROP_SAMPLE_RATE,
            feedback=0.0,
          )
        }
      }
      processed.gain(
        feedback_gain,
        bind=@graph.ParamBind(Ctl::Param("gain", Gain)),
      )
    })
  }) catch {
    error =>
      abort("generator produced an invalid mono feedback patch: \{error}")
  }
}

///|
/// Generate a valid stereo feedback cycle graph from a seed.
fn gen_stereo_feedback_graph(seed : Int32) -> @graph.Patch[Ctl] {
  let s = prop_seed(seed)
  let constant_val = 0.1 + (s % 9).to_double() * 0.1
  let feedback_gain = 0.05 + (s % 18).to_double() * 0.05
  let stereo_gain_val = 0.1 + (s / 3 % 9).to_double() * 0.1
  let pan_pos = ((s % 20).to_double() - 10.0) / 10.0
  @graph.Patch::build_stereo(p => {
    let c = p.constant(constant_val)
    let mono_loop = p.feedback(fb => {
      (c + fb).gain(feedback_gain).pan(pan_pos).gain(stereo_gain_val).mixdown()
    })
    mono_loop.pan(pan_pos).gain(stereo_gain_val)
  }) catch {
    error =>
      abort("generator produced an invalid stereo feedback patch: \{error}")
  }
}

///|
fn buffers_identical(
  a : ArrayView[Float],
  b : ArrayView[Float],
  count : Int32,
) -> Bool {
  for i = 0; i < count; i = i + 1 {
    if a[i] != b[i] {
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
fn compile_mono(patch : @graph.Patch[Ctl]) -> @graph.PatchRuntime[Ctl] {
  let context = prop_context()
  try! @graph.PatchRuntime(patch, context, channels=Mono)
}

///|
fn compile_stereo(patch : @graph.Patch[Ctl]) -> @graph.PatchRuntime[Ctl] {
  let context = prop_context()
  try! @graph.PatchRuntime(patch, context, channels=Stereo)
}

///|
fn run_mono(
  compiled : @graph.PatchRuntime[Ctl],
  num_blocks : Int32,
) -> Array[Double] {
  let output = compiled.output().left()
  let samples : Array[Double] = Array(capacity=num_blocks * PROP_BLOCK_SIZE)
  for _block = 0; _block < num_blocks; _block = _block + 1 {
    compiled.process()
    for s = 0; s < PROP_BLOCK_SIZE; s = s + 1 {
      samples.push(output[s].to_double())
    }
  }
  samples
}

///|
fn run_stereo(
  compiled : @graph.PatchRuntime[Ctl],
  num_blocks : Int32,
) -> (Array[Double], Array[Double]) {
  let left = compiled.output().left()
  let right = compiled.output().right()
  let left_samples : Array[Double] = Array(
    capacity=num_blocks * PROP_BLOCK_SIZE,
  )
  let right_samples : Array[Double] = Array(
    capacity=num_blocks * PROP_BLOCK_SIZE,
  )
  for _block = 0; _block < num_blocks; _block = _block + 1 {
    compiled.process()
    for s = 0; s < PROP_BLOCK_SIZE; s = s + 1 {
      left_samples.push(left[s].to_double())
      right_samples.push(right[s].to_double())
    }
  }
  (left_samples, right_samples)
}

///|
test "prop: mono linear chain — compile twice, process identically" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let patch = gen_mono_graph(seed)
      let a = run_mono(compile_mono(patch), PROP_NUM_BLOCKS)
      let b = run_mono(compile_mono(patch), PROP_NUM_BLOCKS)
      samples_identical(a, b)
    },
    max_success=200,
  )
}

///|
test "prop: mono binary combinator — compile twice, process identically" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let patch = gen_binary_graph(seed)
      let a = run_mono(compile_mono(patch), PROP_NUM_BLOCKS)
      let b = run_mono(compile_mono(patch), PROP_NUM_BLOCKS)
      samples_identical(a, b)
    },
    max_success=200,
  )
}

///|
test "prop: mono ADSR graph — compile twice, process identically" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let patch = gen_adsr_graph(seed)
      let context = prop_context()
      let compiled_a = try! @graph.PatchRuntime(patch, context)
      let compiled_b = try! @graph.PatchRuntime(patch, context)
      if !(compiled_a.set_gate(Ctl::Gate("env"), true) is Applied) ||
        compiled_b.set_gate(Ctl::Gate("env"), true) != Applied {
        return false
      }
      let out_a = compiled_a.output().left()
      let out_b = compiled_b.output().left()
      let attack_identical = for _block in 0..<PROP_NUM_BLOCKS; same = true {
        compiled_a.process()
        compiled_b.process()
        if !buffers_identical(out_a, out_b, PROP_BLOCK_SIZE) {
          continue false
        }
        continue same
      } nobreak {
        same
      }
      if !(compiled_a.set_gate(Ctl::Gate("env"), false) is Applied) ||
        compiled_b.set_gate(Ctl::Gate("env"), false) != Applied {
        return false
      }
      let release_identical = for
        _block in 0..<PROP_NUM_BLOCKS
        same = attack_identical {
        compiled_a.process()
        compiled_b.process()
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

///|
test "prop: stereo graph — compile twice, process identically" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let patch = gen_stereo_graph(seed)
      let (la, ra) = run_stereo(compile_stereo(patch), PROP_NUM_BLOCKS)
      let (lb, rb) = run_stereo(compile_stereo(patch), PROP_NUM_BLOCKS)
      samples_identical(la, lb) && samples_identical(ra, rb)
    },
    max_success=200,
  )
}

///|
test "prop: mono feedback cycle — compile twice, process identically" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let patch = gen_mono_feedback_graph(seed)
      let a = run_mono(compile_mono(patch), PROP_NUM_BLOCKS)
      let b = run_mono(compile_mono(patch), PROP_NUM_BLOCKS)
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
      let patch = gen_mono_feedback_graph(s)
      let context = prop_context()
      let compiled_a = try! @graph.PatchRuntime(patch, context)
      let compiled_b = try! @graph.PatchRuntime(patch, context)
      let new_gain = 0.05 + (s / 13 % 18).to_double() * 0.05
      let out_a = compiled_a.output().left()
      let out_b = compiled_b.output().left()
      compiled_a.process()
      compiled_b.process()
      if !buffers_identical(out_a, out_b, PROP_BLOCK_SIZE) {
        return false
      }
      if compiled_a.set(Ctl::Param("gain", @graph.NodeParam::Gain), new_gain) !=
        Applied ||
        compiled_b.set(Ctl::Param("gain", @graph.NodeParam::Gain), new_gain) !=
        Applied {
        return false
      }
      compiled_a.process()
      compiled_b.process()
      buffers_identical(out_a, out_b, PROP_BLOCK_SIZE)
    },
    max_success=200,
  )
}

///|
test "prop: stereo feedback cycle — compile twice, process identically" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let patch = gen_stereo_feedback_graph(seed)
      let (la, ra) = run_stereo(compile_stereo(patch), PROP_NUM_BLOCKS)
      let (lb, rb) = run_stereo(compile_stereo(patch), PROP_NUM_BLOCKS)
      samples_identical(la, lb) && samples_identical(ra, rb)
    },
    max_success=200,
  )
}

///|
test "prop: runtime param update is deterministic across compilations" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let s = prop_seed(seed)
      let freq = 200.0 + (s % 600).to_double()
      let gain_val = 0.1 + (s % 9).to_double() * 0.1
      let new_gain = 0.05 + (s / 7 % 9).to_double() * 0.1
      let patch : @graph.Patch[Ctl] = try! @graph.Patch::build(p => {
        p
        .oscillator(p.constant(freq), waveform=Sine)
        .gain(gain_val, bind=@graph.ParamBind(Ctl::Param("gain", Gain)))
      })
      let context = prop_context()
      let compiled_a = try! @graph.PatchRuntime(patch, context)
      let compiled_b = try! @graph.PatchRuntime(patch, context)
      if compiled_a.set(Ctl::Param("gain", @graph.NodeParam::Gain), new_gain) !=
        Applied ||
        compiled_b.set(Ctl::Param("gain", @graph.NodeParam::Gain), new_gain) !=
        Applied {
        return false
      }
      compiled_a.process()
      compiled_b.process()
      buffers_identical(
        compiled_a.output().left(),
        compiled_b.output().left(),
        PROP_BLOCK_SIZE,
      )
    },
    max_success=200,
  )
}

///|
test "prop: runtime control variants are deterministic" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let s = prop_seed(seed)
      let variant = s % 3
      let context = prop_context()
      match variant {
        0 => {
          let cutoff = 500.0 + (s % 3000).to_double()
          let q = 0.5 + (s % 10).to_double() * 0.1
          let new_cutoff = 200.0 + (s / 3 % 4000).to_double()
          let new_q = 0.5 + (s / 7 % 10).to_double() * 0.1
          let patch : @graph.Patch[Ctl] = try! @graph.Patch::build(p => {
            p
            .oscillator(p.constant(440.0), waveform=Saw)
            .lowpass(
              cutoff_hz=cutoff,
              q~,
              cutoff_bind=@graph.ParamBind(Ctl::Param("filter", Cutoff)),
              q_bind=@graph.ParamBind(Ctl::Param("filter", Q)),
            )
          })
          let ca = try! @graph.PatchRuntime(patch, context)
          let cb = try! @graph.PatchRuntime(patch, context)
          ca.process()
          cb.process()
          if ca.set(Ctl::Param("filter", @graph.NodeParam::Cutoff), new_cutoff) !=
            Applied ||
            cb.set(Ctl::Param("filter", @graph.NodeParam::Cutoff), new_cutoff) !=
            Applied ||
            ca.set(Ctl::Param("filter", @graph.NodeParam::Q), new_q) != Applied ||
            cb.set(Ctl::Param("filter", @graph.NodeParam::Q), new_q) != Applied {
            return false
          }
          ca.process()
          cb.process()
          buffers_identical(
            ca.output().left(),
            cb.output().left(),
            PROP_BLOCK_SIZE,
          )
        }
        1 => {
          let max_samples = 8 + s % 56
          let initial_delay = 1 + s % (max_samples / 2)
          let new_delay = 1 + s / 3 % max_samples
          let patch : @graph.Patch[Ctl] = try! @graph.Patch::build(p => {
            p
            .oscillator(p.constant(220.0), waveform=Sine)
            .delay(
              max_delay=max_samples.to_double() / PROP_SAMPLE_RATE,
              delay=initial_delay.to_double() / PROP_SAMPLE_RATE,
              feedback=0.3,
              delay_bind=@graph.ParamBind(Ctl::Param("delay", DelayTime)),
            )
          })
          let ca = try! @graph.PatchRuntime(patch, context)
          let cb = try! @graph.PatchRuntime(patch, context)
          ca.process()
          cb.process()
          if ca.set(
              Ctl::Param("delay", @graph.NodeParam::DelayTime),
              new_delay.to_double() / PROP_SAMPLE_RATE,
            ) !=
            Applied ||
            cb.set(
              Ctl::Param("delay", @graph.NodeParam::DelayTime),
              new_delay.to_double() / PROP_SAMPLE_RATE,
            ) !=
            Applied {
            return false
          }
          ca.process()
          cb.process()
          buffers_identical(
            ca.output().left(),
            cb.output().left(),
            PROP_BLOCK_SIZE,
          )
        }
        _ => {
          let attack = 0.001 + (s % 5).to_double() * 0.001
          let decay = 0.001 + (s / 3 % 5).to_double() * 0.001
          let sustain = 0.2 + (s / 7 % 8).to_double() * 0.1
          let release = 0.002 + (s / 11 % 10).to_double() * 0.001
          let patch : @graph.Patch[Ctl] = try! @graph.Patch::build(p => {
            let gate = p.gate(Ctl::Gate("env"))
            let env = p.adsr(gate~, attack~, decay~, sustain~, release~)
            env * p.oscillator(p.constant(440.0), waveform=Sine)
          })
          let ca = try! @graph.PatchRuntime(patch, context)
          let cb = try! @graph.PatchRuntime(patch, context)
          if !(ca.set_gate(Ctl::Gate("env"), true) is Applied) ||
            cb.set_gate(Ctl::Gate("env"), true) != Applied {
            return false
          }
          ca.process()
          cb.process()
          if !buffers_identical(
              ca.output().left(),
              cb.output().left(),
              PROP_BLOCK_SIZE,
            ) {
            return false
          }
          if !(ca.set_gate(Ctl::Gate("env"), false) is Applied) ||
            cb.set_gate(Ctl::Gate("env"), false) != Applied {
            return false
          }
          ca.process()
          cb.process()
          buffers_identical(
            ca.output().left(),
            cb.output().left(),
            PROP_BLOCK_SIZE,
          )
        }
      }
    },
    max_success=200,
  )
}

///|
test "prop: mono graphs produce finite output" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let patch = gen_mono_graph(seed)
      let compiled = compile_mono(patch)
      let output = compiled.output().left()
      compiled.process()
      let all_finite = for s in 0..<PROP_BLOCK_SIZE {
        if !output[s].is_finite() {
          break false
        }
      } nobreak {
        true
      }
      all_finite && compiled.last_sanitized_count() == 0
    },
    max_success=200,
  )
}

///|
test "prop: stereo graphs produce finite output" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let patch = gen_stereo_graph(seed)
      let compiled = compile_stereo(patch)
      let left = compiled.output().left()
      let right = compiled.output().right()
      compiled.process()
      let all_finite = for s in 0..<PROP_BLOCK_SIZE {
        if !left[s].is_finite() || !right[s].is_finite() {
          break false
        }
      } nobreak {
        true
      }
      all_finite && compiled.last_sanitized_count() == 0
    },
    max_success=200,
  )
}

///|
test "prop: mono feedback graphs produce finite output" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let patch = gen_mono_feedback_graph(seed)
      let compiled = compile_mono(patch)
      let output = compiled.output().left()
      let all_finite = for _block in 0..<PROP_NUM_BLOCKS; finite = true {
        compiled.process()
        let block_finite = for s in 0..<PROP_BLOCK_SIZE {
          if !output[s].is_finite() {
            break false
          }
        } nobreak {
          true
        }
        if !block_finite || compiled.last_sanitized_count() != 0 {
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
      let patch = gen_stereo_feedback_graph(seed)
      let compiled = compile_stereo(patch)
      let left = compiled.output().left()
      let right = compiled.output().right()
      let all_finite = for _block in 0..<PROP_NUM_BLOCKS; finite = true {
        compiled.process()
        let block_finite = for s in 0..<PROP_BLOCK_SIZE {
          if !left[s].is_finite() || !right[s].is_finite() {
            break false
          }
        } nobreak {
          true
        }
        if !block_finite || compiled.last_sanitized_count() != 0 {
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
      ignore(@graph.PatchRuntime(generate(seed), context, channels=Mono)) catch {
        error => fail("mono seed \{seed}: \{error}")
      }
    }
    for generate in [gen_stereo_graph, gen_stereo_feedback_graph] {
      ignore(@graph.PatchRuntime(generate(seed), context, channels=Stereo)) catch {
        error => fail("stereo seed \{seed}: \{error}")
      }
    }
  }
}

///|
fn prop_context() -> DspContext {
  DspContext(
    sample_rate=SampleRate(PROP_SAMPLE_RATE),
    block_size=PROP_BLOCK_SIZE,
  ) catch {
    _ => abort("invalid property context")
  }
}
