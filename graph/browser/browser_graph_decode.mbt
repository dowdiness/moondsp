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
fn graph_json_number(
  node : Json,
  key : String,
  index : Int32,
) -> Double raise GraphDecodeError {
  guard node is Object(fields) &&
    fields.get(key) is Some(Number(value, ..)) &&
    !value.is_nan() &&
    !value.is_inf() else {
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
  guard value >= 0.0 && value < count.to_double() && @math.floor(value) == value else {
    raise InvalidDescription("Input index is outside the graph", Some(index))
  }
  value.to_int()
}

///|
// References are browser authoring metadata, not additional DSP nodes.
// Binding IDs belong to this mount; parameter defaults stay in the nodes.
fn graph_json_param(
  node : Json,
  key : String,
  index : Int32,
  defaults : Map[String, Double],
  bindings : Map[String, Array[Int32]],
  targets : Array[BrowserTarget],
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
      guard defaults.get(name) is Some(value) && bindings.get(name) is Some(ids) else {
        raise InvalidDescription("Unknown parameter \{name}", Some(index))
      }
      let target_id = targets.length()
      ids.push(target_id)
      targets.push(BrowserTarget::Param(index))
      { value, key: Some(target_id), }
    }
    _ => { value: graph_json_number(node, key, index), key: None, }
  }
}

///|
fn bind_if_key(
  sig : @graph.Signal[Int32],
  p : ParsedParam,
  param : @graph.NodeParam,
) -> @graph.Signal[Int32] {
  match p.key {
    Some(k) => sig.bind(k, param)
    None => sig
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
  let defaults : Map[String, Double] = Map([])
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
        guard initial is Number(value, ..) && !value.is_nan() && !value.is_inf() else {
          raise InvalidDescription(
            "Expected finite initial value for \{name}",
            None,
          )
        }
        defaults[name] = value
        bindings[name] = []
      }
    }
    Some(_) =>
      raise InvalidDescription("Expected parameter declarations object", None)
  }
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
          freq=graph_json_param(
            node, "frequency", index, defaults, bindings, targets,
          ),
        )
      }
      { "type": String("adsr"), .. } =>
        ParsedBrowserNode::Adsr(
          attack=graph_json_param(
            node, "attack", index, defaults, bindings, targets,
          ),
          decay=graph_json_param(
            node, "decay", index, defaults, bindings, targets,
          ),
          sustain=graph_json_param(
            node, "sustain", index, defaults, bindings, targets,
          ),
          release=graph_json_param(
            node, "release", index, defaults, bindings, targets,
          ),
          gate_key=None,
        )
      { "type": String("biquad"), .. } => {
        let mode = match node {
          { "mode": String(mode), .. } =>
            match mode {
              "lowpass" => @moondsp.BiquadMode::LowPass
              "highpass" => @moondsp.BiquadMode::HighPass
              "bandpass" => @moondsp.BiquadMode::BandPass
              _ => raise InvalidDescription("Unknown biquad mode", Some(index))
            }
          _ => raise InvalidDescription("Expected biquad mode", Some(index))
        }
        ParsedBrowserNode::Biquad(
          input=graph_json_input_field(node, "input", count, index),
          mode~,
          cutoff=graph_json_param(
            node, "cutoff", index, defaults, bindings, targets,
          ),
          q=graph_json_param(node, "q", index, defaults, bindings, targets),
        )
      }
      { "type": String("gain"), .. } =>
        ParsedBrowserNode::Gain(
          input=graph_json_input_field(node, "input", count, index),
          gain=graph_json_param(
            node, "gain", index, defaults, bindings, targets,
          ),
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
  for name, target_ids in bindings {
    guard !target_ids.is_empty() else {
      raise InvalidDescription("Unused parameter \{name}", None)
    }
  }
  match fields.get("gates") {
    None => ()
    Some(Object(gate_names)) => {
      guard gate_names.length() <= 64 else {
        raise InvalidDescription("A graph may declare at most 64 gates", None)
      }
      for name, target in gate_names {
        guard target is Number(index, ..) &&
          (!index.is_nan() && !index.is_inf()) &&
          index >= 0.0 &&
          index < count.to_double() &&
          @math.floor(index) == index else {
          raise InvalidDescription("Invalid gate target for \{name}", None)
        }
        let idx = index.to_int()
        guard parsed[idx]
          is Adsr(attack~, decay~, sustain~, release~, gate_key=None) else {
          raise InvalidDescription("Invalid gate target for \{name}", Some(idx))
        }
        let target_id = targets.length()
        gates[name] = target_id
        targets.push(BrowserTarget::Gate(idx))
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
  guard output_index is Some(out_idx) && parsed[out_idx] is Output(input=out_in) else {
    raise InvalidDescription("Missing output", None)
  }
  // Check reachability and acyclic wiring from `out_in`.
  let state : FixedArray[Int32] = FixedArray::make(count, 0) // 0=unvisited, 1=visiting, 2=done
  fn visit(idx : Int32) -> Unit raise GraphDecodeError {
    if state[idx] == 2 {
      return
    }
    if state[idx] == 1 {
      raise InvalidDescription("Feedback cycle is not supported", Some(idx))
    }
    state[idx] = 1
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
    state[idx] = 2
  }
  visit(out_in)
  for target in targets {
    let idx = target_node_index(target)
    if state[idx] != 2 {
      raise InvalidDescription("Orphan binding", Some(idx))
    }
  }
  let memo : FixedArray[@graph.Signal[Int32]?] = FixedArray::make(count, None)
  let builder_to_source : Array[Int32] = []
  let patch = @graph.Patch::build(b => {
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
              builder_to_source.push(idx)
              let osc = b.oscillator(freq_sig, waveform~)
              builder_to_source.push(idx)
              osc
            }
            Adsr(attack~, decay~, sustain~, release~, gate_key~) => {
              let env = b.adsr(
                gate?=gate_key.map(k => b.gate(k)),
                attack=attack.value,
                decay=decay.value,
                sustain=sustain.value,
                release=release.value,
              )
              builder_to_source.push(idx)
              bind_if_key(
                bind_if_key(
                  bind_if_key(bind_if_key(env, attack, Attack), decay, Decay),
                  sustain,
                  Sustain,
                ),
                release,
                Release,
              )
            }
            Biquad(input~, mode~, cutoff~, q~) => {
              let f = emit(input).biquad(
                mode~,
                cutoff_hz=cutoff.value,
                q=q.value,
              )
              builder_to_source.push(idx)
              bind_if_key(bind_if_key(f, cutoff, Cutoff), q, Q)
            }
            Gain(input~, gain~) => {
              let g = emit(input).gain(gain.value)
              builder_to_source.push(idx)
              bind_if_key(g, gain, Gain)
            }
            Mul(input0~, input1~) => {
              let m = emit(input0) * emit(input1)
              builder_to_source.push(idx)
              m
            }
            Output(_) => abort("output already rejected as input")
          }
          memo[idx] = Some(sig)
          sig
        }
      }
    }
    emit(out_in)
  }) catch {
    InvalidParamValue(node_name, param, value) =>
      raise InvalidDescription(
        "Parameter \{param} value \{value} is outside its valid range",
        source_index_for_builder_name(node_name, builder_to_source),
      )
    error => raise InvalidDescription(@debug.to_string(error), None)
  }
  patch
}

///|
fn source_index_for_builder_name(
  node_name : String,
  builder_to_source : Array[Int32],
) -> Int32? {
  guard node_name.length() >= 2 && node_name[0] == 'n' else { return None }
  let mut idx : Int32 = 0
  for i in 1..<node_name.length() {
    let ch = node_name[i].to_int()
    guard ch >= '0'.to_int() && ch <= '9'.to_int() else { return None }
    idx = idx * 10 + (ch - '0'.to_int())
  }
  if idx >= 0 && idx < builder_to_source.length() {
    Some(builder_to_source[idx])
  } else {
    None
  }
}
