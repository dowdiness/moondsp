///|
let all_graph_params : Array[@graph.GraphParam] = [
  Value,
  Frequency,
  Amount,
  Position,
  Threshold,
  Cutoff,
  Q,
  Feedback,
  DelayTime,
  Attack,
  Decay,
  Sustain,
  Release,
  Number,
  Pitch,
  Speed,
  Begin,
  End,
]

///|
/// A node of one kind, named "node", that may read "src" (mono) or "wide"
/// (stereo), with the parameters it can set and a range to draw each from.
/// `stereo` is whether the node's output is stereo.
priv struct ParamCase {
  kind : @graph.DspNodeKind
  stereo : Bool
  gated : Bool
  params : Array[(@graph.GraphParam, Double, Double)]
  make : ((@graph.GraphParam) -> Double) -> @graph.DspNode
}

///|
/// A delay reading `input` whose maximum delay is `max_delay`; it draws its
/// delay time from that whole domain.
fn delay_case(input : String, stereo : Bool, max_delay : Double) -> ParamCase {
  {
    kind: Delay,
    stereo,
    gated: false,
    params: [(Feedback, -0.9, 0.9), (DelayTime, 0.0, max_delay)],
    make: v => {
      @graph.DspNode::delay(
        input~,
        max_delay~,
        delay=v(DelayTime),
        feedback=v(Feedback),
      )
    },
  }
}

///|
/// The maximum delay of `case`'s delay node: the top of its delay-time range.
fn case_max_delay(case : ParamCase) -> Double {
  match case.params.iter().find_first(entry => entry.0 is DelayTime) {
    Some((_, _, high)) => high
    None => 0.0
  }
}

///|
/// The channel-keeping stages reading `input`.
fn keeping_cases(input : String, stereo : Bool) -> Array[ParamCase] {
  [
    {
      kind: Gain,
      stereo,
      gated: false,
      params: [(Amount, -2.0, 2.0)],
      make: v => @graph.DspNode::gain(input, v(Amount)),
    },
    {
      kind: Clip,
      stereo,
      gated: false,
      params: [(Threshold, 0.1, 2.0)],
      make: v => @graph.DspNode::clip(input, v(Threshold)),
    },
    {
      kind: Biquad,
      stereo,
      gated: false,
      params: [(Cutoff, 50.0, 10000.0), (Q, 0.3, 5.0)],
      make: v => {
        @graph.DspNode::biquad(
          input~,
          mode=LowPass,
          cutoff_hz=v(Cutoff),
          q=v(Q),
        )
      },
    },
    delay_case(input, stereo, 0.01),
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
      make: v => @graph.DspNode::constant(v(Value)),
    },
    {
      kind: Oscillator,
      stereo: false,
      gated: false,
      params: [(Frequency, 20.0, 2000.0)],
      make: v => @graph.DspNode::oscillator(Saw, v(Frequency)),
    },
    {
      kind: Oscillator,
      stereo: false,
      gated: false,
      params: [],
      make: _ => @graph.DspNode::oscillator_from("src", Sine),
    },
    {
      kind: Noise,
      stereo: false,
      gated: false,
      params: [],
      make: _ => @graph.DspNode::noise(3),
    },
    {
      kind: Gain,
      stereo: false,
      gated: false,
      params: [(Amount, -2.0, 2.0)],
      make: v => {
        @graph.DspNode::envelope_gain(
          input="src",
          envelope="src",
          amount=v(Amount),
        )
      },
    },
    {
      kind: Pan,
      stereo: true,
      gated: false,
      params: [(Position, -1.0, 1.0)],
      make: v => @graph.DspNode::pan("src", v(Position)),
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
      make: v => {
        @graph.DspNode::adsr(
          attack=v(Attack),
          decay=v(Decay),
          sustain=v(Sustain),
          release=v(Release),
        )
      },
    },
    {
      kind: SamplePlayer,
      stereo: false,
      gated: false,
      params: [
        (Number, 0.0, 1.0),
        (Pitch, 40.0, 80.0),
        (Speed, 0.5, 2.0),
        (Begin, 0.0, 0.5),
        (End, 0.5, 1.0),
      ],
      make: v => {
        @graph.DspNode::sample_player(
          number=v(Number),
          pitch=v(Pitch),
          speed=v(Speed),
          begin=v(Begin),
          end=v(End),
        )
      },
    },
    {
      kind: Mix,
      stereo: false,
      gated: false,
      params: [],
      make: _ => @graph.DspNode::mix("src", "src"),
    },
    {
      kind: Mul,
      stereo: false,
      gated: false,
      params: [],
      make: _ => @graph.DspNode::mul("src", "src"),
    },
    {
      kind: StereoMixDown,
      stereo: false,
      gated: false,
      params: [],
      make: _ => @graph.DspNode::stereo_mixdown("wide"),
    },
  ]
  cases.push_iter(keeping_cases("src", false).iter())
  cases.push_iter(keeping_cases("wide", true).iter())
  cases
}

///|
/// Where a case's node plays: fed by a constant instead of an oscillator,
/// inside a loop that mixes its output, scaled, back into "src", and
/// followed by a tail that flips its channel count.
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
/// Whether the graph of `case` at `place` plays stereo.
fn param_stereo(case : ParamCase, place : ParamPlace) -> Bool {
  case.stereo != place.tailed
}

///|
/// The graph around the case's node at `place`. Only a mono node can feed
/// the mono loop.
fn param_document(
  case : ParamCase,
  place : ParamPlace,
  value : (@graph.GraphParam) -> Double,
) -> @graph.GraphDocument raise @graph.GraphDocumentError {
  let source = if place.constant {
    @graph.DspNode::constant(0.75)
  } else {
    @graph.DspNode::oscillator(Saw, 330.0)
  }
  let entries = if place.looped && !case.stereo {
    [
      ("osc", source),
      ("src", @graph.DspNode::mix("osc", "fb")),
      ("fb", @graph.DspNode::gain("node", 0.25)),
    ]
  } else {
    [("src", source)]
  }
  entries.push(("wide", @graph.DspNode::pan("src", 0.3)))
  entries.push(("node", (case.make)(value)))
  let last = if place.tailed {
    entries.push(
      (
        "tail",
        if case.stereo {
          @graph.DspNode::stereo_mixdown("node")
        } else {
          @graph.DspNode::pan("node", -0.4)
        },
      ),
    )
    "tail"
  } else {
    "node"
  }
  entries.push(("out", @graph.DspNode::output(last)))
  @graph.GraphDocument::of(entries)
}

///|
fn param_context() -> DspContext raise {
  let store = @dsp.SampleStore(entries=2, max_length=512, capacity=1024)
  for entry in 0..<2 {
    let data = FixedArray::makei(512, i => {
      Float::from_double((i * (entry + 3) % 64).to_double() / 64.0 - 0.5)
    })
    guard store.register(entry, data, root_pitch=60.0) is None else {
      abort("register")
    }
  }
  DspContext(sample_rate=SampleRate(48000.0), block_size=64, samples=store)
}

///|
/// A running graph around the case's node, compiled or played by a topology
/// controller, with a `set` that writes one of its parameters through one of
/// the public control paths, the graph's `last_rejection`, and its
/// `reset_runtime_state` when it has one.
priv struct ParamRig {
  process : () -> Array[Double]
  set : (@graph.GraphParam, Double) -> @graph.GraphControlError?
  last_rejection : () -> @graph.GraphRejection[Ctl]?
  gate : (Bool) -> Unit
  reset : (() -> Unit)?
}

///|
fn param_rig(
  case : ParamCase,
  place : ParamPlace,
  value : (@graph.GraphParam) -> Double,
  through_control : Bool,
  controller : Bool,
  ctx : DspContext,
) -> ParamRig raise {
  let document = param_document(case, place, value)
  let stereo = param_stereo(case, place)
  let (rig, reset) : (GraphRig, (() -> Unit)?) = if controller {
    (controller_rig(document, ctl_bindings(document), stereo, 0, ctx).0, None)
  } else {
    let dsp = @graph.Dsp::compile(
      controlled(document),
      ctx,
      channels=rig_channels(stereo),
    )
    (dsp_rig(dsp, ctx), Some(() => dsp.reset_runtime_state()))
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
/// A value of `param` from `low` to `high`; a whole one for `Number`.
fn ChannelsGen::param_between(
  self : ChannelsGen,
  param : @graph.GraphParam,
  low : Double,
  high : Double,
) -> Double {
  if param is Number {
    let least = low.to_int()
    (least + self.next(high.to_int() - least + 1)).to_double()
  } else {
    self.between(low, high)
  }
}

///|
fn param_default(case : ParamCase, param : @graph.GraphParam) -> Double {
  for entry in case.params {
    if entry.0 == param {
      let middle = (entry.1 + entry.2) / 2.0
      return if param is Number { middle.floor() } else { middle }
    }
  }
  abort("no default")
}

///|
/// The case's defaults, with `value` for `param`.
fn authored_with(
  case : ParamCase,
  param : @graph.GraphParam,
  value : Double,
) -> (@graph.GraphParam) -> Double {
  p => if p == param { value } else { param_default(case, p) }
}

///|
/// Setting a parameter sounds as authoring it, wherever its node plays; a
/// reset then sounds as the graph authored with its defaults.
fn setting_matches_authoring(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let ctx = param_context()
  for case in param_cases() {
    for entry in case.params {
      let (param, low, high) = entry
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
      guard (set.set)(param, value) is None &&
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

///|
fn only_listed_params_are_settable(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  for case in param_cases() {
    let graph = @graph.AnalyzedGraph::analyze(
      param_document(case, plain_place, p => param_default(case, p)),
    )
    for param in all_graph_params {
      let listed = case.params.iter().any(entry => entry.0 == param)
      let bound : Result[_, @graph.ControlBindingError] = try
        @graph.BoundTemplate::of(graph, [
          @graph.ControlBinding::graph(key=gen.next(3), node="node", param~),
        ])
      catch {
        error => Err(error)
      } noraise {
        template => Ok(template)
      }
      guard (listed && bound is Ok(_)) ||
        (
          !listed &&
          bound is Err(InvalidParamForNode(0, node, rejected)) &&
          node == "node" &&
          rejected == param
        ) else {
        return false
      }
    }
  }
  true
}

///|
test "prop: a node sets exactly its kind's parameters" {
  @qc.quick_check_fn(
    seed => only_listed_params_are_settable(seed) catch { _ => false },
    max_success=20,
  )
}
