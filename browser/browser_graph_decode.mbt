///|
// The browser wire format lowers directly to a `Patch[Int32]` via
// `Patch::build`. An error names the description index of the offending node,
// or `None` for the whole graph.
priv suberror GraphDecodeError {
  InvalidDescription(String, Int32?)
}

///|
/// A declared control target: a parameter or the gate of the node at an
/// index of the description. Its position in the target list is its binding.
priv enum BrowserTarget {
  Param(Int32)
  Gate(Int32)
}

///|
/// Self-contained result of decoding a browser wire graph JSON.
priv struct DecodedBrowserGraph {
  patch : @graph.Patch[Int32]
  bindings : Map[String, Array[Int32]]
  gates : Map[String, Int32]
  targets : Array[BrowserTarget]
}

///|
priv enum ParsedParam {
  Constant(Double)
  Bound(key~ : Int32, default~ : Double)
}

///|
priv enum ParsedBrowserNode {
  Oscillator(waveform~ : @moondsp.Waveform, freq~ : ParsedParam)
  Adsr(
    attack~ : ParsedParam,
    decay~ : ParsedParam,
    sustain~ : ParsedParam,
    release~ : ParsedParam,
  )
  Biquad(
    input~ : Int32,
    mode~ : @moondsp.BiquadMode,
    cutoff~ : ParsedParam,
    q~ : ParsedParam,
  )
  Gain(input~ : Int32, gain~ : ParsedParam)
  Mul(input0~ : Int32, input1~ : Int32)
  Output(input~ : Int32)
}

///|
priv enum VisitState {
  Unvisited
  Visiting
  Done
}

///|
priv struct BrowserDecodeContext {
  defaults : Map[String, Double]
  bindings : Map[String, Array[Int32]]
  targets : Array[BrowserTarget]
}

///|
fn parse_node_index(value : Double, count : Int32) -> Int32? {
  guard value.is_finite() &&
    value >= 0.0 &&
    value < count.to_double() &&
    value.floor() == value else {
    return None
  }
  Some(value.to_int())
}

///|
fn graph_json_number(
  node : Json,
  key : String,
  index : Int32,
) -> Double raise GraphDecodeError {
  guard node is Object(fields) &&
    fields.get(key) is Some(Number(value, ..)) &&
    value.is_finite() else {
    raise InvalidDescription("Expected finite numeric \{key}", Some(index))
  }
  value
}

///|
fn graph_json_input_field(
  node : Json,
  key : String,
  count : Int32,
  index : Int32,
) -> Int32 raise GraphDecodeError {
  let value = graph_json_number(node, key, index)
  guard parse_node_index(value, count) is Some(input_index) else {
    raise InvalidDescription("Input index is outside the graph", Some(index))
  }
  input_index
}

///|
// References are browser authoring metadata, not additional DSP nodes.
// Binding IDs belong to this mount; parameter defaults stay in the nodes.
fn BrowserDecodeContext::param(
  self : BrowserDecodeContext,
  node : Json,
  key : String,
  index : Int32,
) -> ParsedParam raise GraphDecodeError {
  guard node is Object(fields) else {
    raise InvalidDescription("Expected node object", Some(index))
  }
  match fields.get(key) {
    Some(Object(reference)) => {
      guard reference.length() == 1 &&
        reference is { "param": String(name), .. } else {
        raise InvalidDescription(
          "Expected a parameter reference for \{key}",
          Some(index),
        )
      }
      guard self.defaults.get(name) is Some(default) &&
        self.bindings.get(name) is Some(ids) else {
        raise InvalidDescription("Unknown parameter \{name}", Some(index))
      }
      let key = self.targets.length()
      ids.push(key)
      self.targets.push(BrowserTarget::Param(index))
      Bound(key~, default~)
    }
    _ => Constant(graph_json_number(node, key, index))
  }
}

///|
fn setting_of(
  b : @graph.PatchBuilder[Int32],
  p : ParsedParam,
) -> &@graph.SettingInput {
  match p {
    Bound(key~, default~) => b.bind(key, default~) as &@graph.SettingInput
    Constant(value) => value
  }
}

///|
fn parse_params(
  json : Json,
  ctx : BrowserDecodeContext,
) -> Unit raise GraphDecodeError {
  match json {
    { "params": Object(params), .. } => {
      guard params.length() <= 256 else {
        raise InvalidDescription(
          "A graph may declare at most 256 parameters",
          None,
        )
      }
      for name, initial in params {
        guard initial is Number(value, ..) && value.is_finite() else {
          raise InvalidDescription(
            "Expected finite initial value for \{name}",
            None,
          )
        }
        ctx.defaults[name] = value
        ctx.bindings[name] = []
      }
    }
    { "params": _, .. } =>
      raise InvalidDescription("Expected parameter declarations object", None)
    _ => ()
  }
}

///|
fn parse_nodes(
  nodes : Array[Json],
  ctx : BrowserDecodeContext,
) -> (Array[ParsedBrowserNode], Int32?) raise GraphDecodeError {
  let count = nodes.length()
  let parsed : Array[ParsedBrowserNode] = Array(capacity=count)
  let output_index = for index, node in nodes; output_index = (None : Int32?) {
    let (parsed_node, next_output) = match node {
      { "type": String("oscillator"), .. } => {
        let waveform : @moondsp.Waveform = match node {
          { "waveform": String("sine"), .. } => Sine
          { "waveform": String("saw"), .. } => Saw
          { "waveform": String("square"), .. } => Square
          { "waveform": String("triangle"), .. } => Triangle
          { "waveform": String(_), .. } =>
            raise InvalidDescription("Unknown oscillator waveform", Some(index))
          _ =>
            raise InvalidDescription(
              "Expected oscillator waveform",
              Some(index),
            )
        }
        (
          ParsedBrowserNode::Oscillator(
            waveform~,
            freq=ctx.param(node, "frequency", index),
          ),
          output_index,
        )
      }
      { "type": String("adsr"), .. } =>
        (
          ParsedBrowserNode::Adsr(
            attack=ctx.param(node, "attack", index),
            decay=ctx.param(node, "decay", index),
            sustain=ctx.param(node, "sustain", index),
            release=ctx.param(node, "release", index),
          ),
          output_index,
        )
      { "type": String("biquad"), .. } => {
        let mode : @moondsp.BiquadMode = match node {
          { "mode": String("lowpass"), .. } => LowPass
          { "mode": String("highpass"), .. } => HighPass
          { "mode": String("bandpass"), .. } => BandPass
          { "mode": String(_), .. } =>
            raise InvalidDescription("Unknown biquad mode", Some(index))
          _ => raise InvalidDescription("Expected biquad mode", Some(index))
        }
        (
          ParsedBrowserNode::Biquad(
            input=graph_json_input_field(node, "input", count, index),
            mode~,
            cutoff=ctx.param(node, "cutoff", index),
            q=ctx.param(node, "q", index),
          ),
          output_index,
        )
      }
      { "type": String("gain"), .. } =>
        (
          ParsedBrowserNode::Gain(
            input=graph_json_input_field(node, "input", count, index),
            gain=ctx.param(node, "gain", index),
          ),
          output_index,
        )
      { "type": String("mul"), .. } =>
        (
          ParsedBrowserNode::Mul(
            input0=graph_json_input_field(node, "input0", count, index),
            input1=graph_json_input_field(node, "input1", count, index),
          ),
          output_index,
        )
      { "type": String("output"), .. } => {
        guard output_index is None else {
          raise InvalidDescription("Multiple outputs", None)
        }
        (
          ParsedBrowserNode::Output(
            input=graph_json_input_field(node, "input", count, index),
          ),
          Some(index),
        )
      }
      _ =>
        raise InvalidDescription(
          "Unknown or incomplete node description",
          Some(index),
        )
    }
    parsed.push(parsed_node)
    continue next_output
  } nobreak {
    output_index
  }
  (parsed, output_index)
}

///|
fn parse_gates(
  json : Json,
  parsed : Array[ParsedBrowserNode],
  ctx : BrowserDecodeContext,
) -> (Map[String, Int32], FixedArray[Int32?]) raise GraphDecodeError {
  let count = parsed.length()
  let gates : Map[String, Int32] = Map([])
  let gate_keys : FixedArray[Int32?] = FixedArray::make(count, None)
  match json {
    { "gates": Object(gate_names), .. } => {
      guard gate_names.length() <= 64 else {
        raise InvalidDescription("A graph may declare at most 64 gates", None)
      }
      for name, target in gate_names {
        guard target is Number(index, ..) &&
          parse_node_index(index, count) is Some(idx) else {
          raise InvalidDescription("Invalid gate target for \{name}", None)
        }
        guard parsed[idx] is Adsr(..) && gate_keys[idx] is None else {
          raise InvalidDescription("Invalid gate target for \{name}", Some(idx))
        }
        let target_id = ctx.targets.length()
        gates[name] = target_id
        ctx.targets.push(BrowserTarget::Gate(idx))
        gate_keys[idx] = Some(target_id)
      }
    }
    { "gates": _, .. } =>
      raise InvalidDescription("Expected gate declarations object", None)
    _ => ()
  }
  (gates, gate_keys)
}

///|
/// Check reachability and acyclic wiring from `out_in`, ensuring no bound
/// target is orphaned.
fn verify_acyclic_reachability(
  parsed : Array[ParsedBrowserNode],
  out_in : Int32,
  targets : Array[BrowserTarget],
) -> Unit raise GraphDecodeError {
  let state : FixedArray[VisitState] = FixedArray::make(
    parsed.length(),
    Unvisited,
  )
  fn visit(idx : Int32) -> Unit raise GraphDecodeError {
    match state[idx] {
      Done => return
      Visiting =>
        raise InvalidDescription("Feedback cycle is not supported", Some(idx))
      Unvisited => ()
    }
    state[idx] = Visiting
    match parsed[idx] {
      Oscillator(_) | Adsr(_) => ()
      Biquad(input~, ..) | Gain(input~, ..) => visit(input)
      Mul(input0~, input1~) => {
        visit(input0)
        visit(input1)
      }
      Output(_) =>
        raise InvalidDescription(
          "Output node cannot be used as an input",
          Some(idx),
        )
    }
    state[idx] = Done
  }
  visit(out_in)
  for target in targets {
    let idx = target_node_index(target)
    guard state[idx] is Done else {
      raise InvalidDescription("Orphan binding", Some(idx))
    }
  }
}

///|
fn emit_browser_patch(
  parsed : Array[ParsedBrowserNode],
  gate_keys : FixedArray[Int32?],
  out_in : Int32,
) -> @graph.Patch[Int32] raise GraphDecodeError {
  let memo : FixedArray[@graph.Signal[Int32]?] = FixedArray::make(
    parsed.length(),
    None,
  )
  let builder_to_source : Array[Int32] = []
  @graph.Patch::build(b => {
    fn emit(idx : Int32) -> @graph.Signal[Int32] {
      if memo[idx] is Some(sig) {
        return sig
      }
      let sig = match parsed[idx] {
        Oscillator(waveform~, freq~) => {
          let freq_sig = match freq {
            Bound(key~, default~) => b.param(key, default~)
            Constant(value) => b.constant(value)
          }
          b.oscillator(freq_sig, waveform~)
        }
        Adsr(attack~, decay~, sustain~, release~) =>
          b.adsr(
            gate?=gate_keys[idx].map(k => b.gate(k)),
            attack=setting_of(b, attack),
            decay=setting_of(b, decay),
            sustain=setting_of(b, sustain),
            release=setting_of(b, release),
          )
        Biquad(input~, mode~, cutoff~, q~) =>
          emit(input).biquad(
            mode~,
            cutoff_hz=match cutoff {
              Bound(key~, default~) =>
                b.bind(key, default~) as &@graph.FreqInput
              Constant(value) => value
            },
            q=setting_of(b, q),
          )
        Gain(input~, gain~) => emit(input).gain(setting_of(b, gain))
        Mul(input0~, input1~) => emit(input0) * emit(input1)
        Output(_) => abort("output already rejected as input")
      }
      while builder_to_source.length() < b.node_count() {
        builder_to_source.push(idx)
      }
      memo[idx] = Some(sig)
      sig
    }
    emit(out_in)
  }) catch {
    InvalidParamValue(node=node_idx, param~, value~) =>
      raise InvalidDescription(
        "Parameter \{param} value \{value} is outside its valid range",
        builder_to_source.get(node_idx),
      )
    error => raise InvalidDescription(@debug.to_string(error), None)
  }
}

///|
/// Decode the browser wire JSON directly into a bound `@graph.Patch[Int32]`
/// and its control metadata.
fn decode_browser_graph(
  text : String,
) -> DecodedBrowserGraph raise GraphDecodeError {
  let json = @json.parse(text) catch {
    _ => raise InvalidDescription("Invalid graph JSON", None)
  }
  guard json is { "nodes": Array(nodes), .. } &&
    nodes.length() > 0 &&
    nodes.length() <= 64 else {
    raise InvalidDescription("A graph must contain 1 to 64 nodes", None)
  }
  let ctx : BrowserDecodeContext = {
    defaults: Map([]),
    bindings: Map([]),
    targets: [],
  }
  parse_params(json, ctx)
  let (parsed, output_index) = parse_nodes(nodes, ctx)
  for name, target_ids in ctx.bindings {
    guard !target_ids.is_empty() else {
      raise InvalidDescription("Unused parameter \{name}", None)
    }
  }
  let (gates, gate_keys) = parse_gates(json, parsed, ctx)
  guard output_index is Some(out_idx) && parsed[out_idx] is Output(input=out_in) else {
    raise InvalidDescription("Missing output", None)
  }
  verify_acyclic_reachability(parsed, out_in, ctx.targets)
  let patch = emit_browser_patch(parsed, gate_keys, out_in)
  { patch, bindings: ctx.bindings, gates, targets: ctx.targets, }
}
