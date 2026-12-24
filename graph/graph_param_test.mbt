///|
priv enum ParamNodeShape {
  PConstant
  POscillatorFrom
  PNoise
  PEnvelopeGain
  PPan
  PAdsr
  PDecay
  PSamplePlayer
  PMix
  PMul
  PStereoMixDown
  PMonoGain
  PMonoClip
  PMonoBiquad
  PSignalBiquad
  PMonoDelay(Double)
  PStereoGain
  PStereoClip
  PStereoBiquad
  PStereoDelay(Double)
}

///|
priv struct ParamCase {
  kind : @graph.NodeKind
  stereo : Bool
  gated : Bool
  params : Array[(@graph.NodeParam, Double, Double)]
  shape : ParamNodeShape
}

///|
fn delay_case(stereo : Bool, max_delay : Double) -> ParamCase {
  {
    kind: Delay,
    stereo,
    gated: false,
    params: [(Feedback, -0.9, 0.9), (DelayTime, 0.0, max_delay)],
    shape: if stereo {
      PStereoDelay(max_delay)
    } else {
      PMonoDelay(max_delay)
    },
  }
}

///|
fn case_max_delay(case : ParamCase) -> Double {
  match case.params.iter().find_first(entry => entry.0 is DelayTime) {
    Some((_, _, high)) => high
    None => 0.0
  }
}

///|
fn keeping_cases(stereo : Bool) -> Array[ParamCase] {
  [
    {
      kind: Gain,
      stereo,
      gated: false,
      params: [(Gain, -2.0, 2.0)],
      shape: if stereo {
        PStereoGain
      } else {
        PMonoGain
      },
    },
    {
      kind: Clip,
      stereo,
      gated: false,
      params: [(Threshold, 0.1, 2.0)],
      shape: if stereo {
        PStereoClip
      } else {
        PMonoClip
      },
    },
    {
      kind: Biquad,
      stereo,
      gated: false,
      params: [(Cutoff, 50.0, 10000.0), (Q, 0.3, 5.0)],
      shape: if stereo {
        PStereoBiquad
      } else {
        PMonoBiquad
      },
    },
    delay_case(stereo, 0.01),
  ]
}

///|
fn param_cases() -> Array[ParamCase] {
  let cases : Array[ParamCase] = [
    {
      kind: Constant,
      stereo: false,
      gated: false,
      params: [(Value, -2.0, 2.0)],
      shape: PConstant,
    },
    {
      kind: Oscillator,
      stereo: false,
      gated: false,
      params: [],
      shape: POscillatorFrom,
    },
    { kind: Noise, stereo: false, gated: false, params: [], shape: PNoise, },
    {
      kind: Gain,
      stereo: false,
      gated: false,
      params: [(Gain, -2.0, 2.0)],
      shape: PEnvelopeGain,
    },
    {
      kind: Pan,
      stereo: true,
      gated: false,
      params: [(Position, -1.0, 1.0)],
      shape: PPan,
    },
    {
      kind: Decay,
      stereo: false,
      gated: true,
      params: [(Decay, 0.0, 0.05)],
      shape: PDecay,
    },
    {
      kind: Biquad,
      stereo: false,
      gated: false,
      params: [(Q, 0.3, 5.0)],
      shape: PSignalBiquad,
    },
    {
      kind: Adsr,
      stereo: false,
      gated: true,
      params: [
        (Attack, 0.0, 0.002),
        (Decay, 0.0, 0.002),
        (Sustain, 0.0, 1.0),
        (Release, 0.0, 0.002),
      ],
      shape: PAdsr,
    },
    {
      kind: SamplePlayer,
      stereo: true,
      gated: false,
      params: [
        (Sample, 0.0, 1.0),
        (Pitch, 40.0, 80.0),
        (Speed, 0.5, 2.0),
        (Begin, 0.0, 0.5),
        (End, 0.5, 1.0),
      ],
      shape: PSamplePlayer,
    },
    { kind: Mix, stereo: false, gated: false, params: [], shape: PMix, },
    { kind: Mul, stereo: false, gated: false, params: [], shape: PMul, },
    {
      kind: StereoMixDown,
      stereo: false,
      gated: false,
      params: [],
      shape: PStereoMixDown,
    },
  ]
  cases.push_iter(keeping_cases(false).iter())
  cases.push_iter(keeping_cases(true).iter())
  cases
}

///|
priv struct ParamPlace {
  constant : Bool
  looped : Bool
  tailed : Bool
}

///|
let plain_place : ParamPlace = {
  constant: false,
  looped: false,
  tailed: false,
}

///|
fn ParamPlace::random(gen : ChannelsGen) -> ParamPlace {
  {
    constant: gen.next(2) == 0,
    looped: gen.next(2) == 0,
    tailed: gen.next(2) == 0,
  }
}

///|
fn param_stereo(case : ParamCase, place : ParamPlace) -> Bool {
  case.stereo != place.tailed
}

///|
fn[K] find_setting(
  p : @graph.PatchBuilder[K],
  targets : Array[(K, @graph.NodeParam, @graph.ControlUnit, Double)],
  param : @graph.NodeParam,
  default : Double,
) -> &@graph.SettingInput {
  for target in targets {
    if target.1 == param {
      return p.bind(target.0, default~, unit=target.2, scale=target.3)
        as &@graph.SettingInput
    }
  }
  default
}

///|
fn[K] find_cutoff(
  p : @graph.PatchBuilder[K],
  targets : Array[(K, @graph.NodeParam, @graph.ControlUnit, Double)],
  value : (@graph.NodeParam) -> Double,
) -> &@graph.FreqInput {
  match find_target(targets, Cutoff) {
    Some((key, unit, scale)) =>
      p.bind(key, default=value(Cutoff), unit~, scale~) as &@graph.FreqInput
    None => value(Cutoff)
  }
}

///|
fn[K] find_optional_setting(
  p : @graph.PatchBuilder[K],
  targets : Array[(K, @graph.NodeParam, @graph.ControlUnit, Double)],
  param : @graph.NodeParam,
) -> &@graph.SettingInput? {
  for target in targets {
    if target.1 == param {
      return Some(
        p.bind(target.0, unit=target.2, scale=target.3) as &@graph.SettingInput,
      )
    }
  }
  None
}

///|
fn[K] find_target(
  targets : Array[(K, @graph.NodeParam, @graph.ControlUnit, Double)],
  param : @graph.NodeParam,
) -> (K, @graph.ControlUnit, Double)? {
  for target in targets {
    if target.1 == param {
      return Some((target.0, target.2, target.3))
    }
  }
  None
}

///|
fn[K] build_mono_param_node(
  p : @graph.PatchBuilder[K],
  case : ParamCase,
  src : @graph.Signal[K],
  wide : @graph.StereoSignal[K],
  value : (@graph.NodeParam) -> Double,
  gate : @graph.GateSignal[K]?,
  targets : Array[(K, @graph.NodeParam, @graph.ControlUnit, Double)],
) -> @graph.Signal[K] {
  let s = param => find_setting(p, targets, param, value(param))
  match case.shape {
    PConstant =>
      match find_target(targets, Value) {
        Some((key, unit, scale)) =>
          p.param(key, default=value(Value), unit~, scale~)
        None => p.constant(value(Value))
      }
    POscillatorFrom => p.oscillator(src, waveform=Sine)
    PNoise => p.noise(seed=3U)
    PEnvelopeGain => src.shaped_by(src, level=s(Gain))
    PAdsr =>
      p.adsr(
        gate?,
        attack=s(Attack),
        decay=s(Decay),
        sustain=s(Sustain),
        release=s(Release),
      )
    PMix => src + src
    PMul => src * src
    PStereoMixDown => wide.mixdown()
    PMonoGain => src.gain(s(Gain))
    PMonoClip => src.clip(s(Threshold))
    PMonoBiquad => src.lowpass(cutoff_hz=find_cutoff(p, targets, value), q=s(Q))
    PSignalBiquad => src.lowpass(cutoff_hz=p.constant(1000.0), q=s(Q))
    PDecay => p.decay(gate?, time=s(Decay))
    PMonoDelay(max_delay) =>
      src.delay(
        max_delay_s=max_delay,
        delay_s=s(DelayTime),
        feedback=s(Feedback),
      )
    _ => abort("expected mono ParamCase")
  }
}

///|
fn[K] build_stereo_param_node(
  p : @graph.PatchBuilder[K],
  case : ParamCase,
  src : @graph.Signal[K],
  wide : @graph.StereoSignal[K],
  value : (@graph.NodeParam) -> Double,
  targets : Array[(K, @graph.NodeParam, @graph.ControlUnit, Double)],
) -> @graph.StereoSignal[K] {
  let s = param => find_setting(p, targets, param, value(param))
  match case.shape {
    PPan => src.pan(s(Position))
    PSamplePlayer =>
      p.sample_player(
        number=s(Sample),
        pitch=s(Pitch),
        speed=s(Speed),
        begin=s(Begin),
        end=s(End),
        loop_samples?=find_optional_setting(p, targets, LoopSamples),
      )
    PStereoGain => wide.gain(s(Gain))
    PStereoClip => wide.clip(s(Threshold))
    PStereoBiquad =>
      wide.lowpass(cutoff_hz=find_cutoff(p, targets, value), q=s(Q))
    PStereoDelay(max_delay) =>
      wide.delay(
        max_delay_s=max_delay,
        delay_s=s(DelayTime),
        feedback=s(Feedback),
      )
    _ => abort("expected stereo ParamCase")
  }
}

///|
/// Build a patch around `case` at `place`, binding `targets` (and optional `gate_key`)
/// to the node under test.
fn[K : Eq] param_patch(
  case : ParamCase,
  place : ParamPlace,
  value : (@graph.NodeParam) -> Double,
  targets : Array[(K, @graph.NodeParam, @graph.ControlUnit, Double)],
  gate_key? : K,
) -> @graph.Patch[K] raise @graph.PatchError {
  let build_src = (p : @graph.PatchBuilder[K]) => {
    if place.constant {
      p.constant(0.75)
    } else {
      p.oscillator(p.constant(330.0), waveform=Saw)
    }
  }
  let make_gate = (p : @graph.PatchBuilder[K]) => {
    match gate_key {
      Some(k) => Some(p.gate(k))
      None => None
    }
  }
  if param_stereo(case, place) {
    @graph.Patch::build_stereo(p => {
      if case.stereo {
        let src = build_src(p)
        let wide = src.pan(0.3)
        build_stereo_param_node(p, case, src, wide, value, targets)
      } else if place.looped {
        let osc = build_src(p)
        let node_out = p.feedback(fb => {
          let src = osc + fb.gain(0.25)
          let wide = src.pan(0.3)
          build_mono_param_node(
            p,
            case,
            src,
            wide,
            value,
            make_gate(p),
            targets,
          )
        })
        node_out.pan(-0.4)
      } else {
        let src = build_src(p)
        let wide = src.pan(0.3)
        build_mono_param_node(p, case, src, wide, value, make_gate(p), targets).pan(
          -0.4,
        )
      }
    })
  } else {
    @graph.Patch::build(p => {
      if case.stereo {
        let src = build_src(p)
        let wide = src.pan(0.3)
        build_stereo_param_node(p, case, src, wide, value, targets).mixdown()
      } else if place.looped {
        let osc = build_src(p)
        p.feedback(fb => {
          let src = osc + fb.gain(0.25)
          let wide = src.pan(0.3)
          build_mono_param_node(
            p,
            case,
            src,
            wide,
            value,
            make_gate(p),
            targets,
          )
        })
      } else {
        let src = build_src(p)
        let wide = src.pan(0.3)
        build_mono_param_node(p, case, src, wide, value, make_gate(p), targets)
      }
    })
  }
}

///|
fn param_context() -> DspContext raise {
  let store = try! @dsp.SampleStore(
    max_entries=2,
    max_frames=FrameCount(512),
    capacity=ScalarCount(1024),
  )
  for entry in 0..<2 {
    let data = FixedArray::makei(512, i => {
      Float::from_double((i * (entry + 3) % 64).to_double() / 64.0 - 0.5)
    })
    guard store.register(
        layout=Mono,
        id=entry,
        data,
        root_pitch=@pitch.RootPitch::assume_valid(60.0),
      )
      is None else {
      abort("register")
    }
  }
  DspContext(sample_rate=SampleRate(48000.0), block_size=64, samples=store)
}

///|
priv struct ParamRig {
  process : () -> Array[Double]
  set : (@graph.NodeParam, Double) -> @graph.ControlStatus
  last_rejection : () -> @graph.PatchRejection[Ctl]?
  gate : (Bool) -> Unit
  reset : (() -> Unit)?
}

///|
fn param_rig(
  case : ParamCase,
  place : ParamPlace,
  value : (@graph.NodeParam) -> Double,
  through_control : Bool,
  live : Bool,
  ctx : DspContext,
) -> ParamRig raise {
  let targets : Array[(Ctl, @graph.NodeParam, @graph.ControlUnit, Double)] = case.params.map(entry => {
      (Ctl::Param("node", entry.0), entry.0, @graph.ControlUnit::Linear, 1.0)
    },
  )
  let patch = if case.gated {
    param_patch(case, place, value, targets, gate_key=Ctl::Gate("node"))
  } else {
    param_patch(case, place, value, targets)
  }
  let stereo = param_stereo(case, place)
  let (rig, reset) : (GraphRig, (() -> Unit)?) = if live {
    let lp = @graph.PatchRuntime(patch, ctx, channels=rig_channels(stereo))
    (dsp_rig(lp, ctx), None)
  } else {
    let dsp = @graph.PatchRuntime(patch, ctx, channels=rig_channels(stereo))
    (dsp_rig(dsp, ctx), Some(() => dsp.reset()))
  }
  {
    process: rig.block,
    set: (param, v) => {
      let key = Ctl::Param("node", param)
      if through_control {
        (rig.set_all)([(key, v)])
      } else {
        (rig.set)(key, v)
      }
    },
    last_rejection: rig.last_rejection,
    gate: on => ignore((rig.set)(Ctl::Gate("node"), if on { 1.0 } else { 0.0 })),
    reset,
  }
}

///|
fn param_runs(rig : ParamRig, gated : Bool) -> Array[Double] {
  let samples = []
  if gated {
    (rig.gate)(true)
  }
  for block in 0..<6 {
    if gated && block == 3 {
      (rig.gate)(false)
    }
    samples.push_iter((rig.process)().iter())
  }
  samples
}

///|
fn ChannelsGen::param_between(
  self : ChannelsGen,
  param : @graph.NodeParam,
  low : Double,
  high : Double,
) -> Double {
  if param is Sample {
    let least = low.to_int()
    (least + self.next(high.to_int() - least + 1)).to_double()
  } else {
    self.between(low, high)
  }
}

///|
fn param_default(case : ParamCase, param : @graph.NodeParam) -> Double {
  for entry in case.params {
    if entry.0 == param {
      let middle = (entry.1 + entry.2) / 2.0
      return if param is Sample { middle.floor() } else { middle }
    }
  }
  abort("no default")
}

///|
fn authored_with(
  case : ParamCase,
  param : @graph.NodeParam,
  value : Double,
) -> (@graph.NodeParam) -> Double {
  p => if p == param { value } else { param_default(case, p) }
}

///|
fn setting_matches_authoring(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let ctx = param_context()
  for case in param_cases() {
    for (param, low, high) in case.params {
      let value = gen.param_between(param, low, high)
      let place = ParamPlace::random(gen)
      let defaults = p => param_default(case, p)
      let authored = param_rig(
        case,
        place,
        authored_with(case, param, value),
        false,
        false,
        ctx,
      )
      let set = param_rig(
        case,
        place,
        defaults,
        gen.next(2) == 0,
        gen.next(2) == 0,
        ctx,
      )
      guard (set.set)(param, value) is Applied &&
        param_runs(authored, case.gated) == param_runs(set, case.gated) else {
        return false
      }
      if set.reset is Some(reset) {
        reset()
        let fresh = param_rig(case, place, defaults, false, false, ctx)
        guard param_runs(set, case.gated) == param_runs(fresh, case.gated) else {
          return false
        }
      }
    }
  }
  true
}

///|
test "prop: setting a parameter at runtime sounds the same as authoring it" {
  @qc.quick_check_fn(
    seed => setting_matches_authoring(seed) catch { _ => false },
    max_success=40,
  )
}
