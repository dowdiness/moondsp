///|
const PROOF_DEFAULT_FREQ : Double = 440.0

///|
const PROOF_DEFAULT_GAIN : Double = 0.3

///|
const PROOF_CLIP_THRESHOLD : Double = 0.95

///|
const PROOF_DEFAULT_PAN : Double = 0.0

///|
const PROOF_DEFAULT_CUTOFF : Double = 1800.0

///|
const PROOF_FILTER_Q : Double = 0.707

///|
const PROOF_DELAY_CAPACITY : Int32 = 128

///|
const PROOF_OSC_GAIN : Double = 0.2

///|
const PROOF_MAX_FEEDBACK_GAIN : Double = 0.95

///|
const PROOF_MONO_FEEDBACK_DEFAULT_CONSTANT : Double = 1.0

///|
const PROOF_MONO_FEEDBACK_CLIP_THRESHOLD : Double = 1.0

///|
const PROOF_HOT_SWAP_OLD_CONSTANT : Double = 0.25

///|
const PROOF_HOT_SWAP_NEW_CONSTANT : Double = 0.75

///|
const PROOF_HOT_SWAP_CROSSFADE_SAMPLES : Int32 = 128

///|
const PROOF_TOPOLOGY_EDIT_INSERTED_GAIN : Double = 0.5

///|
const PROOF_TOPOLOGY_EDIT_CROSSFADE_SAMPLES : Int32 = 1024

///|
const PROOF_STEREO_TOPOLOGY_EDIT_OLD_PAN : Double = 0.0

///|
const PROOF_STEREO_TOPOLOGY_EDIT_NEW_PAN : Double = 1.0

///|
const PROOF_STEREO_TOPOLOGY_EDIT_CROSSFADE_SAMPLES : Int32 = 128

///|
priv enum ProofErrorCode {
  NotInitialized
  CompileRejected
  TopologyQueue
  RuntimeControl
  Init
}

///|
fn ProofErrorCode::to_int32(self : ProofErrorCode) -> Int32 {
  match self {
    NotInitialized => 1
    CompileRejected => 2
    TopologyQueue => 3
    RuntimeControl => 4
    Init => 5
  }
}

///|
priv struct ProofError {
  code : ProofErrorCode
  message : String
}

///|
priv enum ProofMode {
  MonoFeedback
  StereoFeedback
  MonoHotSwap
  StereoHotSwap
  MonoTopologyEdit
  StereoTopologyEdit
}

///|
fn ProofMode::from_int32(id : Int32) -> ProofMode? {
  match id {
    0 => Some(MonoFeedback)
    1 => Some(StereoFeedback)
    2 => Some(MonoHotSwap)
    3 => Some(StereoHotSwap)
    4 => Some(MonoTopologyEdit)
    5 => Some(StereoTopologyEdit)
    _ => None
  }
}

///|
priv struct MonoFeedbackProof {
  graph : @moondsp.PatchRuntime[String]
  batch : @moondsp.ControlBatch[String]
  constant : @moondsp.ParamHandle[String]
  gain : @moondsp.ParamHandle[String]
}

///|
priv struct StereoFeedbackProof {
  graph : @moondsp.PatchRuntime[String]
  batch : @moondsp.ControlBatch[String]
  sample_rate : Double
  freq : @moondsp.ParamHandle[String]
  gain : @moondsp.ParamHandle[String]
  pan : @moondsp.ParamHandle[String]
  delay : @moondsp.ParamHandle[String]
  cutoff : @moondsp.ParamHandle[String]
}

///|
priv struct MonoTopologyProof {
  topology : @moondsp.PatchRuntime[String]
  level : @moondsp.ParamHandle[String]
  mut gain : Double
  mut inserted : Bool
}

///|
priv struct StereoTopologyProof {
  topology : @moondsp.PatchRuntime[String]
  level : @moondsp.ParamHandle[String]
  mut level_value : Double
}

///|
priv enum ActiveProof {
  Empty
  MonoFeedback(MonoFeedbackProof)
  StereoFeedback(StereoFeedbackProof)
  MonoHotSwap(@moondsp.PatchRuntime[String])
  StereoHotSwap(@moondsp.PatchRuntime[String])
  MonoTopologyEdit(MonoTopologyProof)
  StereoTopologyEdit(StereoTopologyProof)
}

///|
priv struct ProofHost {
  mut active : ActiveProof
  mut error : ProofError?
  mut force_stereo_init_failure : Bool
}

///|
let proof_host : ProofHost = {
  active: Empty,
  error: None,
  force_stereo_init_failure: false,
}

///|
fn clear_proof_error() -> Unit {
  proof_host.error = None
}

///|
fn fail_proof(code : ProofErrorCode, message : String) -> Bool {
  proof_host.error = Some({ code, message, })
  false
}

///|
fn fail_proof_control(
  context : String,
  rejection : @moondsp.PatchRejection[String]?,
) -> Bool {
  fail_proof(
    RuntimeControl,
    "\{context}: \{@debug.to_string(rejection.unwrap())}",
  )
}

///|
fn queue_proof_swap(
  runtime : @moondsp.PatchRuntime[String],
  patch : @moondsp.Patch[String],
  crossfade_samples~ : Int32,
  context~ : String,
) -> Bool {
  try runtime.swap(patch, crossfade_samples~) catch {
    RecompileRejected(error) =>
      fail_proof(
        CompileRejected,
        "\{context}: replacement graph rejected: \{error}",
      )
    error => fail_proof(TopologyQueue, "\{context}: \{@debug.to_string(error)}")
  } noraise {
    _ => {
      clear_proof_error()
      true
    }
  }
}

///|
fn mono_topo_baseline_patch(level : Double) -> @moondsp.Patch[String] {
  try! @moondsp.Patch::build(b => b.param("level", default=level))
}

///|
fn mono_topo_inserted_patch(level : Double) -> @moondsp.Patch[String] {
  try! @moondsp.Patch::build(b => {
    b.param("level", default=level).gain(PROOF_TOPOLOGY_EDIT_INSERTED_GAIN)
  })
}

///|
fn stereo_topo_patch(level : Double, pan : Double) -> @moondsp.Patch[String] {
  try! @moondsp.Patch::build_stereo(b => {
    b.param("level", default=level).pan(pan)
  })
}

///|
fn build_proof(
  mode : ProofMode,
  ctx : @moondsp.DspContext,
) -> ActiveProof raise {
  match mode {
    MonoFeedback => {
      let patch = try! @moondsp.Patch::build(b => {
        let constant = b.param(
          "constant",
          default=PROOF_MONO_FEEDBACK_DEFAULT_CONSTANT,
        )
        b.feedback(prev => {
          (constant + prev)
          .gain(b.bind("gain", default=PROOF_DEFAULT_GAIN))
          .clip(PROOF_MONO_FEEDBACK_CLIP_THRESHOLD)
        })
      })
      let graph = @moondsp.PatchRuntime(patch, ctx, channels=Mono)
      MonoFeedback({
        graph,
        batch: @moondsp.ControlBatch(capacity=2),
        constant: graph.control("constant").unwrap(),
        gain: graph.control("gain").unwrap(),
      })
    }
    StereoFeedback => {
      let patch = try! @moondsp.Patch::build_stereo(b => {
        let osc = b
          .sine(b.param("osc", default=PROOF_DEFAULT_FREQ))
          .gain(PROOF_OSC_GAIN)
        let base_mix = b.constant(1.0) + osc
        let looped = b.feedback(fb => {
          (base_mix + fb).gain(
            b.bind("feedback_gain", default=PROOF_DEFAULT_GAIN),
          )
        })
        looped
        .pan(b.bind("pan", default=PROOF_DEFAULT_PAN))
        .delay(
          max_delay_s=PROOF_DELAY_CAPACITY.to_double() / ctx.sample_rate().hz(),
          delay_s=b.bind("delay", default=0.0),
        )
        .lowpass(
          cutoff_hz=b.bind("filter", default=PROOF_DEFAULT_CUTOFF),
          q=PROOF_FILTER_Q,
        )
        .clip(PROOF_CLIP_THRESHOLD)
      })
      let graph = @moondsp.PatchRuntime(patch, ctx, channels=Stereo)
      StereoFeedback({
        graph,
        batch: @moondsp.ControlBatch(capacity=5),
        sample_rate: ctx.sample_rate().hz(),
        freq: graph.control("osc").unwrap(),
        gain: graph.control("feedback_gain").unwrap(),
        pan: graph.control("pan").unwrap(),
        delay: graph.control("delay").unwrap(),
        cutoff: graph.control("filter").unwrap(),
      })
    }
    MonoHotSwap => {
      let patch : @moondsp.Patch[String] = try! @moondsp.Patch::build(b => {
        b.constant(PROOF_HOT_SWAP_OLD_CONSTANT)
      })
      MonoHotSwap(@moondsp.PatchRuntime(patch, ctx, channels=Mono))
    }
    StereoHotSwap => {
      let patch : @moondsp.Patch[String] = try! @moondsp.Patch::build_stereo(b => {
        b.constant(PROOF_HOT_SWAP_OLD_CONSTANT).pan(0.0)
      })
      StereoHotSwap(@moondsp.PatchRuntime(patch, ctx, channels=Stereo))
    }
    MonoTopologyEdit => {
      let topology = @moondsp.PatchRuntime(
        mono_topo_baseline_patch(PROOF_DEFAULT_GAIN),
        ctx,
        channels=Mono,
      )
      MonoTopologyEdit({
        topology,
        level: topology.control("level").unwrap(),
        gain: PROOF_DEFAULT_GAIN,
        inserted: false,
      })
    }
    StereoTopologyEdit => {
      let topology = @moondsp.PatchRuntime(
        stereo_topo_patch(1.0, PROOF_STEREO_TOPOLOGY_EDIT_OLD_PAN),
        ctx,
        channels=Stereo,
      )
      StereoTopologyEdit({
        topology,
        level: topology.control("level").unwrap(),
        level_value: 1.0,
      })
    }
  }
}

///|
#export_name("proof_reset")
pub fn proof_reset() -> Unit {
  proof_host.active = Empty
  proof_host.error = None
  proof_host.force_stereo_init_failure = false
}

///|
/// Force `proof_init` for StereoFeedback to fail so browser tests can verify
/// the mono fallback path.
#export_name("set_force_stereo_init_failure")
pub fn set_force_stereo_init_failure(force : Bool) -> Unit {
  proof_host.force_stereo_init_failure = force
}

///|
/// Initialize the proof host in one of the 6 proof modes:
/// 0=MonoFeedback, 1=StereoFeedback, 2=MonoHotSwap, 3=StereoHotSwap,
/// 4=MonoTopologyEdit, 5=StereoTopologyEdit.
#export_name("proof_init")
pub fn proof_init(
  mode_id : Int32,
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  proof_host.active = Empty
  guard ProofMode::from_int32(mode_id) is Some(mode) else {
    return fail_proof(Init, "proof.init: unknown mode \{mode_id}")
  }
  if mode is StereoFeedback && proof_host.force_stereo_init_failure {
    return fail_proof(Init, "proof.init: forced stereo initialization failure")
  }
  if block_size <= 0 {
    return fail_proof(
      Init,
      "proof.init: block size \{block_size} is not positive",
    )
  }
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(sample_rate),
    block_size~,
  ) catch {
    error => return fail_proof(Init, "proof.init: \{error}")
  }
  let active = build_proof(mode, ctx) catch {
    error => return fail_proof(Init, "proof.init: \{error}")
  }
  proof_host.active = active
  clear_proof_error()
  true
}

///|
/// Queue a proof-specific runtime action:
/// 0 = primary action (hot-swap / insert / stereo pan swap),
/// 1 = delete action (MonoTopologyEdit only).
#export_name("proof_action")
pub fn proof_action(action_id : Int32) -> Bool {
  match (proof_host.active, action_id) {
    (Empty, _) =>
      fail_proof(NotInitialized, "proof.action: graph not initialized")
    (MonoHotSwap(runtime), 0) => {
      let replacement : @moondsp.Patch[String] = try! @moondsp.Patch::build(b => {
        b.constant(PROOF_HOT_SWAP_NEW_CONSTANT)
      })
      queue_proof_swap(
        runtime,
        replacement,
        crossfade_samples=PROOF_HOT_SWAP_CROSSFADE_SAMPLES,
        context="proof.action",
      )
    }
    (StereoHotSwap(runtime), 0) => {
      let replacement : @moondsp.Patch[String] = try! @moondsp.Patch::build_stereo(b => {
          b.constant(PROOF_HOT_SWAP_NEW_CONSTANT).pan(0.0)
        },
      )
      queue_proof_swap(
        runtime,
        replacement,
        crossfade_samples=PROOF_HOT_SWAP_CROSSFADE_SAMPLES,
        context="proof.action",
      )
    }
    (MonoTopologyEdit(proof), 0) => {
      if proof.inserted {
        return fail_proof(TopologyQueue, "proof.action: insert already queued")
      }
      if queue_proof_swap(
          proof.topology,
          mono_topo_inserted_patch(proof.gain),
          crossfade_samples=PROOF_TOPOLOGY_EDIT_CROSSFADE_SAMPLES,
          context="proof.action",
        ) {
        proof.inserted = true
        true
      } else {
        false
      }
    }
    (MonoTopologyEdit(proof), 1) => {
      if !proof.inserted {
        return fail_proof(
          TopologyQueue,
          "proof.action: no inserted node to delete",
        )
      }
      if queue_proof_swap(
          proof.topology,
          mono_topo_baseline_patch(proof.gain),
          crossfade_samples=PROOF_TOPOLOGY_EDIT_CROSSFADE_SAMPLES,
          context="proof.action",
        ) {
        proof.inserted = false
        true
      } else {
        false
      }
    }
    (StereoTopologyEdit(proof), 0) =>
      queue_proof_swap(
        proof.topology,
        stereo_topo_patch(proof.level_value, PROOF_STEREO_TOPOLOGY_EDIT_NEW_PAN),
        crossfade_samples=PROOF_STEREO_TOPOLOGY_EDIT_CROSSFADE_SAMPLES,
        context="proof.action",
      )
    _ =>
      fail_proof(TopologyQueue, "proof.action: unsupported action \{action_id}")
  }
}

///|
/// Render one quantum for the active proof mode.
#export_name("proof_process")
pub fn proof_process(
  freq : Double,
  gain : Double,
  pan : Double,
  delay_samples : Double,
  cutoff : Double,
) -> Bool {
  match proof_host.active {
    Empty => fail_proof(NotInitialized, "proof.process: graph not initialized")
    MonoFeedback(proof) => {
      proof.batch
      ..clear()
      ..set(proof.constant, freq / PROOF_DEFAULT_FREQ)
      .set(proof.gain, gain)
      if !(proof.graph.apply(proof.batch) is Applied) {
        return fail_proof_control("proof.process", proof.graph.last_rejection())
      }
      proof.graph.process()
      clear_proof_error()
      true
    }
    StereoFeedback(proof) => {
      guard gain >= 0.0 && gain <= PROOF_MAX_FEEDBACK_GAIN else {
        return fail_proof(
          RuntimeControl,
          "proof.process: loop gain \{gain} outside 0..\{PROOF_MAX_FEEDBACK_GAIN}",
        )
      }
      proof.batch
      ..clear()
      ..set(proof.freq, freq)
      ..set(proof.gain, gain)
      ..set(proof.pan, pan)
      ..set(proof.delay, delay_samples / proof.sample_rate)
      .set(proof.cutoff, cutoff)
      if !(proof.graph.apply(proof.batch) is Applied) {
        return fail_proof_control("proof.process", proof.graph.last_rejection())
      }
      proof.graph.process()
      clear_proof_error()
      true
    }
    MonoHotSwap(runtime) | StereoHotSwap(runtime) => {
      runtime.process()
      clear_proof_error()
      true
    }
    MonoTopologyEdit(proof) => {
      proof.gain = gain
      if !(proof.topology.set_handle(proof.level, gain) is Applied) {
        return fail_proof_control(
          "proof.process",
          proof.topology.last_rejection(),
        )
      }
      proof.topology.process()
      clear_proof_error()
      true
    }
    StereoTopologyEdit(proof) => {
      proof.level_value = gain
      if !(proof.topology.set_handle(proof.level, gain) is Applied) {
        return fail_proof_control(
          "proof.process",
          proof.topology.last_rejection(),
        )
      }
      proof.topology.process()
      clear_proof_error()
      true
    }
  }
}

///|
fn checked_sample(index : Int32, buffer : ArrayView[Float]) -> Double {
  buffer.get(index).map_or(0.0, Float::to_double)
}

///|
#export_name("proof_left_sample")
pub fn proof_left_sample(index : Int32) -> Double {
  match proof_host.active {
    Empty => 0.0
    MonoFeedback(proof) => checked_sample(index, proof.graph.output().left())
    StereoFeedback(proof) => checked_sample(index, proof.graph.output().left())
    MonoHotSwap(runtime) | StereoHotSwap(runtime) =>
      checked_sample(index, runtime.output().left())
    MonoTopologyEdit(proof) =>
      checked_sample(index, proof.topology.output().left())
    StereoTopologyEdit(proof) =>
      checked_sample(index, proof.topology.output().left())
  }
}

///|
#export_name("proof_right_sample")
pub fn proof_right_sample(index : Int32) -> Double {
  match proof_host.active {
    Empty => 0.0
    MonoFeedback(proof) => checked_sample(index, proof.graph.output().left())
    StereoFeedback(proof) => checked_sample(index, proof.graph.output().right())
    MonoHotSwap(runtime) => checked_sample(index, runtime.output().left())
    StereoHotSwap(runtime) => checked_sample(index, runtime.output().right())
    MonoTopologyEdit(proof) =>
      checked_sample(index, proof.topology.output().left())
    StereoTopologyEdit(proof) =>
      checked_sample(index, proof.topology.output().right())
  }
}

///|
#export_name("proof_error_code")
pub fn proof_error_code() -> Int32 {
  match proof_host.error {
    Some(error) => error.code.to_int32()
    None => 0
  }
}

///|
#export_name("proof_error_length")
pub fn proof_error_length() -> Int32 {
  match proof_host.error {
    Some(error) => error.message.length()
    None => 0
  }
}

///|
#export_name("proof_error_char")
pub fn proof_error_char(i : Int32) -> Int32 {
  match proof_host.error {
    Some(error) => error.message.get(i).map_or(0, UInt16::to_int)
    None => 0
  }
}
