///|
/// Shared graph-test constants reduce repetition, but a wrong edit here can
/// affect multiple test expectations at once. Keep values local when they only
/// matter to a single case.
const STANDARD_SAMPLE_RATE : Double = 48000.0

///|
fn any_double(bits : UInt64) -> Double {
  match bits % 8UL {
    0UL => 1.0 / 0.0
    1UL => -1.0 / 0.0
    2UL => 0.0 / 0.0
    3UL => ((bits >> 3) % 200001UL).to_double() - 100000.0
    _ => bits.reinterpret_as_double()
  }
}

///|
/// A control of a test graph: a node's parameter or an envelope's gate.
#derive(Eq, Debug)
priv enum Ctl {
  Param(String, @graph.NodeParam)
  Gate(String)
}

///|
/// `controls` staged for the slots `slot` resolves; aborts on a key it does
/// not resolve.
fn[K] staged(
  slot : (K) -> @graph.ParamHandle[K]?,
  gate_slot : (K) -> @graph.GateHandle[K]?,
  controls : Array[(K, Double)],
) -> @graph.ControlUpdate[K] {
  let batch = @graph.ControlUpdate(capacity=controls.length()) catch {
    NegativeCapacity(_) => abort("a length is not negative")
  }
  for control in controls {
    match slot(control.0) {
      Some(handle) => ignore(batch.set(handle, control.1))
      None =>
        ignore(batch.set_gate(gate_slot(control.0).unwrap(), control.1 == 1.0))
    }
  }
  batch
}

///|
/// A graph owner behind one surface: `block` plays one block and returns
/// it, the left channel before the right.
priv struct GraphRig {
  block : () -> Array[Double]
  set : (Ctl, Double) -> @graph.ControlStatus
  set_all : (Array[(Ctl, Double)]) -> @graph.ControlStatus
  last_rejection : () -> @graph.PatchRejection[Ctl]?
}

///|
fn rig_channels(stereo : Bool) -> @graph.Channels {
  if stereo {
    Stereo
  } else {
    Mono
  }
}

///|
/// One block of `ctx`'s size from `play`, which renders into `left` and
/// `right`: the left channel, then the right for a stereo output.
fn rig_block(
  ctx : DspContext,
  channels : @graph.Channels,
  play : () -> Unit,
  left : () -> ArrayView[Float],
  right : () -> ArrayView[Float],
) -> () -> Array[Double] {
  let size = ctx.block_size()
  let width = match channels {
    Mono => 1
    Stereo => 2
  }
  () => {
    play()
    let l = left()
    let r = right()
    Array::makei(width * size, i => {
      (if i / size == 0 { l } else { r })[i % size].to_double()
    })
  }
}

///|
/// A rig playing `dsp`.
fn dsp_rig(dsp : @graph.PatchRuntime[Ctl], ctx : DspContext) -> GraphRig {
  {
    block: rig_block(
      ctx,
      dsp.channels(),
      () => dsp.process(),
      () => dsp.output().left(),
      () => dsp.output().right(),
    ),
    set: (key, value) => {
      match key {
        Gate(_) => dsp.set_gate(key, value == 1.0)
        _ => dsp.set(key, value)
      }
    },
    set_all: writes => {
      dsp.apply(
        staged(key => dsp.control(key), key => dsp.gate_control(key), writes),
      )
    },
    last_rejection: () => dsp.last_rejection(),
  }
}

///|
/// `count` blocks of `block`, one after another.
fn blocks_of(block : () -> Array[Double], count : Int32) -> Array[Double] {
  let samples = []
  for _ in 0..<count {
    samples.push_iter(block().iter())
  }
  samples
}

///|
const ADSR_TEST_SAMPLE_RATE : Double = 1000.0

///|
const SMALL_BLOCK_SIZE : Int32 = 4

///|
const LARGE_BLOCK_SIZE : Int32 = 8

///|
const OSCILLATOR_FREQ : Double = 440.0

///|
const NOISE_SEED : UInt32 = 123U

///|
const UNIT_SAMPLE : Double = 1.0

///|
const ZERO_SAMPLE : Float = 0.0

///|
const QUARTER_SAMPLE : Double = 0.25

///|
const HALF_GAIN : Double = 0.5

///|
const CLIP_THRESHOLD : Double = 0.2

///|
const LOWPASS_CUTOFF : Double = 1000.0

///|
const LOWPASS_Q : Double = 0.707

///|
const ADSR_ATTACK : Double = 0.001

///|
const ADSR_DECAY : Double = 0.001

///|
const ADSR_SUSTAIN_LEVEL : Double = 0.25

///|
const ADSR_RELEASE : Double = 0.002

///|
const DELAY_TIME : Double = 2.0 / STANDARD_SAMPLE_RATE

///|
const PAN_CENTER : Double = 0.0
