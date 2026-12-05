///|
// The browser wire format lowers to a graph document named by description
// index. An error names the description index of the offending node, or
// `None` for the whole graph.
priv suberror GraphDecodeError {
  InvalidDescription(String, Int32?)
}

///|
/// A declared control target: a parameter or the gate of the node at an
/// index of the description. Its position in the target list is its binding.
priv enum BrowserTarget {
  Param(Int32, @graph.GraphParam)
  Gate(Int32)
}

///|
fn graph_json_number(
  node : Json,
  key : String,
  index : Int32,
) -> Double raise GraphDecodeError {
  guard node is Object(fields) &&
    fields.get(key) is Some(Number(value, ..)) &&
    @moondsp.is_finite(value) else {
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
fn graph_json_input(
  node : Json,
  names : FixedArray[String],
  index : Int32,
) -> String raise GraphDecodeError {
  names[graph_json_input_field(node, "input", names.length(), index)]
}

///|
// References are browser authoring metadata, not additional DSP nodes.
// Binding IDs belong to this mount; parameter defaults stay in the nodes.
fn graph_json_param(
  node : Json,
  key : String,
  index : Int32,
  param : @graph.GraphParam,
  defaults : Map[String, Double],
  bindings : Map[String, Array[Int32]],
  targets : Array[BrowserTarget],
) -> Double raise GraphDecodeError {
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
      ids.push(targets.length())
      targets.push(BrowserTarget::Param(index, param))
      value
    }
    _ => graph_json_number(node, key, index)
  }
}

///|
/// The graph a description describes, its node at description index `i`
/// named `names[i]`.
fn decode_browser_graph(
  text : String,
  bindings~ : Map[String, Array[Int32]],
  gates~ : Map[String, Int32],
  targets~ : Array[BrowserTarget],
) -> (@graph.GraphDocument, FixedArray[String]) raise GraphDecodeError {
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
        guard initial is Number(value, ..) && @moondsp.is_finite(value) else {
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
  let names = FixedArray::make(nodes.length(), "")
  for index in 0..<nodes.length() {
    names[index] = "n\{index}"
  }
  let decoded : Array[(String, @graph.DspNode)] = []
  for index, node in nodes {
    let graph_node = match node {
      { "type": String("oscillator"), "waveform": String(wave), .. } => {
        let waveform = match wave {
          "sine" => @moondsp.Waveform::Sine
          "saw" => @moondsp.Waveform::Saw
          "square" => @moondsp.Waveform::Square
          "triangle" => @moondsp.Waveform::Triangle
          _ =>
            raise InvalidDescription("Unknown oscillator waveform", Some(index))
        }
        @graph.DspNode::oscillator(
          waveform,
          graph_json_param(
            node,
            "frequency",
            index,
            Frequency,
            defaults,
            bindings,
            targets,
          ),
        )
      }
      { "type": String("adsr"), .. } =>
        @graph.DspNode::adsr(
          attack=graph_json_param(
            node,
            "attack",
            index,
            Attack,
            defaults,
            bindings,
            targets,
          ),
          decay=graph_json_param(
            node,
            "decay",
            index,
            Decay,
            defaults,
            bindings,
            targets,
          ),
          sustain=graph_json_param(
            node,
            "sustain",
            index,
            Sustain,
            defaults,
            bindings,
            targets,
          ),
          release=graph_json_param(
            node,
            "release",
            index,
            Release,
            defaults,
            bindings,
            targets,
          ),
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
        @graph.DspNode::biquad(
          input=graph_json_input(node, names, index),
          mode~,
          cutoff_hz=graph_json_param(
            node,
            "cutoff",
            index,
            Cutoff,
            defaults,
            bindings,
            targets,
          ),
          q=graph_json_param(node, "q", index, Q, defaults, bindings, targets),
        )
      }
      { "type": String("gain"), .. } =>
        @graph.DspNode::gain(
          graph_json_input(node, names, index),
          graph_json_param(
            node,
            "gain",
            index,
            Amount,
            defaults,
            bindings,
            targets,
          ),
        )
      { "type": String("mul"), .. } =>
        @graph.DspNode::mul(
          names[graph_json_input_field(node, "input0", names.length(), index)],
          names[graph_json_input_field(node, "input1", names.length(), index)],
        )
      { "type": String("output"), .. } =>
        @graph.DspNode::output(graph_json_input(node, names, index))
      _ =>
        raise InvalidDescription(
          "Unknown or incomplete node description",
          Some(index),
        )
    }
    decoded.push((names[index], graph_node))
  }
  let document = @graph.GraphDocument::of(decoded) catch {
    InvalidParamValue(name, param, value) =>
      raise InvalidDescription(
        "Parameter \{param} value \{value} is outside its valid range",
        node_index(names, name),
      )
    error => raise InvalidDescription(@debug.to_string(error), None)
  }
  for name, targets in bindings {
    guard !targets.is_empty() else {
      raise InvalidDescription("Unused parameter \{name}", None)
    }
  }
  match fields.get("gates") {
    None => ()
    Some(Object(names)) => {
      guard names.length() <= 64 else {
        raise InvalidDescription("A graph may declare at most 64 gates", None)
      }
      for name, target in names {
        guard target is Number(index, ..) &&
          @moondsp.is_finite(index) &&
          index >= 0.0 &&
          index < nodes.length().to_double() &&
          @math.floor(index) == index else {
          raise InvalidDescription("Invalid gate target for \{name}", None)
        }
        gates[name] = targets.length()
        targets.push(BrowserTarget::Gate(index.to_int()))
      }
    }
    Some(_) =>
      raise InvalidDescription("Expected gate declarations object", None)
  }
  (document, names)
}

///|
/// The description index of the node named `name`, or `None`.
fn node_index(names : FixedArray[String], name : String) -> Int32? {
  for index, candidate in names {
    if candidate == name {
      return Some(index)
    }
  }
  None
}
