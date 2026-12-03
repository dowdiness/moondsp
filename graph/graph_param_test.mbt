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
priv struct ParamCase {
  kind : @graph.DspNodeKind
  stereo : Bool
  gated : Bool
  params : Array[(@graph.GraphParam, Double, Double)]
  make : ((@graph.GraphParam) -> Double) -> @graph.DspNode
}

///|
fn param_cases() -> Array[ParamCase] {
  [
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
      make: v => @graph.DspNode::gain("src", v(Amount)),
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
      kind: Clip,
      stereo: false,
      gated: false,
      params: [(Threshold, 0.1, 2.0)],
      make: v => @graph.DspNode::clip("src", v(Threshold)),
    },
    {
      kind: Biquad,
      stereo: false,
      gated: false,
      params: [(Cutoff, 50.0, 10000.0), (Q, 0.3, 5.0)],
      make: v => {
        @graph.DspNode::biquad(
          input="src",
          mode=LowPass,
          cutoff_hz=v(Cutoff),
          q=v(Q),
        )
      },
    },
    {
      kind: Delay,
      stereo: false,
      gated: false,
      params: [(Feedback, -0.9, 0.9), (DelayTime, 0.0, 0.01)],
      make: v => {
        @graph.DspNode::delay(
          input="src",
          max_delay=0.01,
          delay=v(DelayTime),
          feedback=v(Feedback),
        )
      },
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
/// A running graph around the case's node, with a `set` that writes one of
/// its parameters through one of the public control paths, and the graph's
/// `last_rejection`.
priv struct ParamRig {
  process : () -> Array[Double]
  set : (@graph.GraphParam, Double) -> @graph.GraphControlError?
  last_rejection : () -> @graph.GraphRejection[Ctl]?
  gate : (Bool) -> Unit
}

///|
fn param_rig(
  case : ParamCase,
  value : (@graph.GraphParam) -> Double,
  through_control : Bool,
  ctx : DspContext,
) -> ParamRig raise {
  let template = controlled(
    @graph.GraphDocument::of([
      ("src", @graph.DspNode::oscillator(Saw, 330.0)),
      ("wide", @graph.DspNode::pan("src", 0.3)),
      ("node", (case.make)(value)),
      ("out", @graph.DspNode::output("node")),
    ]),
  )
  if case.stereo {
    let dsp = @graph.StereoDsp::compile(template, ctx)
    let left = AudioBuffer::filled(64)
    let right = AudioBuffer::filled(64)
    {
      process: () => {
        dsp.process(ctx, left, right)
        Array::makei(128, i => {
          if i < 64 {
            left.get(i)
          } else {
            right.get(i - 64)
          }
        })
      },
      set: (param, v) => {
        if through_control {
          dsp.set_all(
            staged(key => dsp.slot(key), [(Ctl::Param("node", param), v)]),
          )
        } else {
          dsp.set(Ctl::Param("node", param), v)
        }
      },
      last_rejection: () => dsp.last_rejection(),
      gate: _ => (),
    }
  } else {
    let dsp = @graph.Dsp::compile(template, ctx)
    let out = AudioBuffer::filled(64)
    {
      process: () => {
        dsp.process(ctx, out)
        Array::makei(64, i => out.get(i))
      },
      set: (param, v) => {
        if through_control {
          dsp.set_all(
            staged(key => dsp.slot(key), [(Ctl::Param("node", param), v)]),
          )
        } else {
          dsp.set(Ctl::Param("node", param), v)
        }
      },
      last_rejection: () => dsp.last_rejection(),
      gate: on => ignore(dsp.set(Ctl::Gate("node"), if on { 1.0 } else { 0.0 })),
    }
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
fn param_default(case : ParamCase, param : @graph.GraphParam) -> Double {
  for entry in case.params {
    if entry.0 == param {
      return (entry.1 + entry.2) / 2.0
    }
  }
  abort("no default")
}

///|
fn setting_matches_authoring(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let ctx = param_context()
  for case in param_cases() {
    for entry in case.params {
      let (param, low, high) = entry
      let value = gen.between(low, high)
      let authored = param_rig(
        case,
        p => if p == param { value } else { param_default(case, p) },
        false,
        ctx,
      )
      let set = param_rig(
        case,
        p => param_default(case, p),
        gen.next(2) == 0,
        ctx,
      )
      guard (set.set)(param, value) is None &&
        param_runs(authored, case.gated) == param_runs(set, case.gated) else {
        return false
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
      @graph.GraphDocument::of([
        ("src", @graph.DspNode::oscillator(Saw, 330.0)),
        ("wide", @graph.DspNode::pan("src", 0.3)),
        ("node", (case.make)(p => param_default(case, p))),
        ("out", @graph.DspNode::output("node")),
      ]),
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
          bound is Err(InvalidParamForNode(node, rejected)) &&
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
