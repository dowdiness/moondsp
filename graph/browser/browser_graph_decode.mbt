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
priv struct ParsedParam {
  value : Double
  key : Int32?
}

///|
priv enum ParsedBrowserNode {
  Oscillator(waveform~ : @moondsp.Waveform, freq~ : ParsedParam)
  Adsr(
    attack~ : ParsedParam,
    decay~ : ParsedParam,
    sustain~ : ParsedParam,
    release~ : ParsedParam,
    gate_key~ : Int32?,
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
fn is_finite(value : Double) -> Bool {
  !value.is_nan() && !value.is_inf()
}

///|
fn parse_node_index(value : Double, count : Int32) -> Int32? {
  guard is_finite(value) &&
    value >= 0.0 &&
    value < count.to_double() &&
    @math.floor(value) == value else {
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
    is_finite(value) else {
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
        reference.get("param") is Some(String(name)) else {
        raise InvalidDescription(
          "Expected a parameter reference for \{key}",
          Some(index),
        )
      }
      guard self.defaults.get(name) is Some(value) &&
        self.bindings.get(name) is Some(ids) else {
        raise InvalidDescription("Unknown parameter \{name}", Some(index))
      }
      let target_id = self.targets.length()
      ids.push(target_id)
      self.targets.push(BrowserTarget::Param(index))
      { value, key: Some(target_id), }
    }
    _ => { value: graph_json_number(node, key, index), key: None, }
  }
}

///|
fn setting_of(
  b : @graph.PatchBuilder[Int32],
  p : ParsedParam,
) -> &@graph.SettingInput {
  match p.key {
    Some(k) => b.bind(k, default=p.value) as &@graph.SettingInput
    None => p.value
  }
}

///|
fn parse_params(
  fields : Map[String, Json],
  ctx : BrowserDecodeContext,
) -> Unit raise GraphDecodeError {
  match fields.get("params") {
    None => ()
    Some(Object(params)) => {
      guard params.length() <= 256 else {
        raise InvalidDescription(
          "A graph may declare at most 256 parameters",
          None,
        )
      }
      for name, initial in params {
        guard initial is Number(value, ..) && is_finite(value) else {
          raise InvalidDescription(
            "Expected finite initial value for \{name}",
            None,
          )
        }
        ctx.defaults[name] = value
        ctx.bindings[name] = []
      }
    }
    Some(_) =>
      raise InvalidDescription("Expected parameter declarations object", None)
  }
}

///|
fn parse_nodes(
  nodes : Array[Json],
  ctx : BrowserDecodeContext,
) -> (Array[ParsedBrowserNode], Int32?) raise GraphDecodeError {
  let count = nodes.length()
  let parsed : Array[ParsedBrowserNode] = Array(capacity=count)
  let mut output_index : Int32? = None
  for index, node in nodes {
    let parsed_node = match node {
      { "type": String("oscillator"), "waveform": String(wave), .. } => {
        let waveform = match wave {
          "sine" => @moondsp.Waveform::Sine
          "saw" => @moondsp.Waveform::Saw
          "square" => @moondsp.Waveform::Square
          "triangle" => @moondsp.Waveform::Triangle
          _ =>
            raise InvalidDescription("Unknown oscillator waveform", Some(index))
        }
        ParsedBrowserNode::Oscillator(
          waveform~,
          freq=ctx.param(node, "frequency", index),
        )
      }
      { "type": String("adsr"), .. } =>
        ParsedBrowserNode::Adsr(
          attack=ctx.param(node, "attack", index),
          decay=ctx.param(node, "decay", index),
          sustain=ctx.param(node, "sustain", index),
          release=ctx.param(node, "release", index),
          gate_key=None,
        )
      { "type": String("biquad"), .. } => {
        let mode = match node {
          { "mode": String("lowpass"), .. } => @moondsp.BiquadMode::LowPass
          { "mode": String("highpass"), .. } => @moondsp.BiquadMode::HighPass
          { "mode": String("bandpass"), .. } => @moondsp.BiquadMode::BandPass
          { "mode": String(_), .. } =>
            raise InvalidDescription("Unknown biquad mode", Some(index))
          _ => raise InvalidDescription("Expected biquad mode", Some(index))
        }
        ParsedBrowserNode::Biquad(
          input=graph_json_input_field(node, "input", count, index),
          mode~,
          cutoff=ctx.param(node, "cutoff", index),
          q=ctx.param(node, "q", index),
        )
      }
      { "type": String("gain"), .. } =>
        ParsedBrowserNode::Gain(
          input=graph_json_input_field(node, "input", count, index),
          gain=ctx.param(node, "gain", index),
        )
      { "type": String("mul"), .. } =>
        ParsedBrowserNode::Mul(
          input0=graph_json_input_field(node, "input0", count, index),
          input1=graph_json_input_field(node, "input1", count, index),
        )
      { "type": String("output"), .. } => {
        if output_index is Some(_) {
          raise InvalidDescription("Multiple outputs", None)
        }
        output_index = Some(index)
        ParsedBrowserNode::Output(
          input=graph_json_input_field(node, "input", count, index),
        )
      }
      _ =>
        raise InvalidDescription(
          "Unknown or incomplete node description",
          Some(index),
        )
    }
    parsed.push(parsed_node)
  }
  (parsed, output_index)
}

///|
fn parse_gates(
  fields : Map[String, Json],
  parsed : Array[ParsedBrowserNode],
  gates : Map[String, Int32],
  ctx : BrowserDecodeContext,
) -> Unit raise GraphDecodeError {
  let count = parsed.length()
  match fields.get("gates") {
    None => ()
    Some(Object(gate_names)) => {
      guard gate_names.length() <= 64 else {
        raise InvalidDescription("A graph may declare at most 64 gates", None)
      }
      for name, target in gate_names {
        guard target is Number(index, ..) &&
          parse_node_index(index, count) is Some(idx) else {
          raise InvalidDescription("Invalid gate target for \{name}", None)
        }
        guard parsed[idx]
          is Adsr(attack~, decay~, sustain~, release~, gate_key=None) else {
          raise InvalidDescription("Invalid gate target for \{name}", Some(idx))
        }
        let target_id = ctx.targets.length()
        gates[name] = target_id
        ctx.targets.push(BrowserTarget::Gate(idx))
        parsed[idx] = Adsr(
          attack~,
          decay~,
          sustain~,
          release~,
          gate_key=Some(target_id),
        )
      }
    }
    Some(_) =>
      raise InvalidDescription("Expected gate declarations object", None)
  }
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
    if !(state[idx] is Done) {
      raise InvalidDescription("Orphan binding", Some(idx))
    }
  }
}

///|
fn emit_browser_patch(
  parsed : Array[ParsedBrowserNode],
  out_in : Int32,
) -> @graph.Patch[Int32] raise GraphDecodeError {
  let memo : FixedArray[@graph.Signal[Int32]?] = FixedArray::make(
    parsed.length(),
    None,
  )
  let builder_to_source : Array[Int32] = []
  @graph.Patch::build(b => {
    fn emit(idx : Int32) -> @graph.Signal[Int32] {
      match memo[idx] {
        Some(sig) => sig
        None => {
          let sig = match parsed[idx] {
            Oscillator(waveform~, freq~) => {
              let freq_sig = match freq.key {
                Some(k) => b.param(k, default=freq.value)
                None => b.constant(freq.value)
              }
              b.oscillator(freq_sig, waveform~)
            }
            Adsr(attack~, decay~, sustain~, release~, gate_key~) =>
              b.adsr(
                gate?=gate_key.map(k => b.gate(k)),
                attack=setting_of(b, attack),
                decay=setting_of(b, decay),
                sustain=setting_of(b, sustain),
                release=setting_of(b, release),
              )
            Biquad(input~, mode~, cutoff~, q~) =>
              emit(input).biquad(
                mode~,
                cutoff_hz=setting_of(b, cutoff),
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
      }
    }
    emit(out_in)
  }) catch {
    InvalidParamValue(node=node_idx, param~, value~) =>
      raise InvalidDescription(
        "Parameter \{param} value \{value} is outside its valid range",
        if node_idx >= 0 && node_idx < builder_to_source.length() {
          Some(builder_to_source[node_idx])
        } else {
          None
        },
      )
    error => raise InvalidDescription(@debug.to_string(error), None)
  }
}

///|
/// Decode the browser wire JSON directly into a bound `@graph.Patch[Int32]`.
fn decode_browser_graph(
  text : String,
  bindings~ : Map[String, Array[Int32]],
  gates~ : Map[String, Int32],
  targets~ : Array[BrowserTarget],
) -> @graph.Patch[Int32] raise GraphDecodeError {
  let json = @json.parse(text) catch {
    _ => raise InvalidDescription("Invalid graph JSON", None)
  }
  guard json is Object(fields) &&
    fields.get("nodes") is Some(Array(nodes)) &&
    nodes.length() > 0 &&
    nodes.length() <= 64 else {
    raise InvalidDescription("A graph must contain 1 to 64 nodes", None)
  }
  let ctx : BrowserDecodeContext = { defaults: Map([]), bindings, targets, }
  parse_params(fields, ctx)
  let (parsed, output_index) = parse_nodes(nodes, ctx)
  for name, target_ids in bindings {
    guard !target_ids.is_empty() else {
      raise InvalidDescription("Unused parameter \{name}", None)
    }
  }
  parse_gates(fields, parsed, gates, ctx)
  guard output_index is Some(out_idx) && parsed[out_idx] is Output(input=out_in) else {
    raise InvalidDescription("Missing output", None)
  }
  verify_acyclic_reachability(parsed, out_in, targets)
  emit_browser_patch(parsed, out_in)
}
