///|
// The browser wire format lowers directly to the internal graph model.
priv suberror GraphDecodeError {
  InvalidDescription(String, Int32)
}

///|
/// A declared control target: a parameter or the gate of the node at an
/// index of the description. Its position in the target list is its binding.
priv enum BrowserTarget {
  Param(Int32, @model.GraphParam)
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
    raise InvalidDescription("Expected finite numeric \{key}", index)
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
    raise InvalidDescription("Input index is outside the graph", index)
  }
  value.to_int()
}

///|
fn graph_json_input(
  node : Json,
  count : Int32,
  index : Int32,
) -> Int32 raise GraphDecodeError {
  graph_json_input_field(node, "input", count, index)
}

///|
// References are browser authoring metadata, not additional DSP nodes.
// Binding IDs belong to this mount; parameter defaults stay in the nodes.
fn graph_json_param(
  node : Json,
  key : String,
  index : Int32,
  param : @model.GraphParam,
  defaults : Map[String, Double],
  bindings : Map[String, Array[Int32]],
  targets : Array[BrowserTarget],
) -> Double raise GraphDecodeError {
  guard node is Object(fields) else {
    raise InvalidDescription("Expected node object", index)
  }
  match fields.get(key) {
    Some(Object(reference)) => {
      guard reference.length() == 1 &&
        reference.get("param") is Some(String(name)) else {
        raise InvalidDescription(
          "Expected a parameter reference for \{key}",
          index,
        )
      }
      guard defaults.get(name) is Some(value) && bindings.get(name) is Some(ids) else {
        raise InvalidDescription("Unknown parameter \{name}", index)
      }
      ids.push(targets.length())
      targets.push(BrowserTarget::Param(index, param))
      value
    }
    _ => graph_json_number(node, key, index)
  }
}

///|
/// Browser representation only: canonical authoring remains Array[DspNode].
fn decode_browser_graph(
  text : String,
  bindings~ : Map[String, Array[Int32]],
  gates~ : Map[String, Int32],
  targets~ : Array[BrowserTarget],
) -> (Array[@model.DspNode], FixedArray[String]) raise GraphDecodeError {
  let json = @json.parse(text) catch {
    _ => raise InvalidDescription("Invalid graph JSON", -1)
  }
  guard json is Object(fields) &&
    fields.get("nodes") is Some(Array(nodes)) &&
    nodes.length() > 0 &&
    nodes.length() <= 64 else {
    raise InvalidDescription("A graph must contain 1 to 64 nodes", -1)
  }
  let defaults : Map[String, Double] = Map([])
  match fields.get("params") {
    None => ()
    Some(Object(params)) => {
      guard params.length() <= 256 else {
        raise InvalidDescription(
          "A graph may declare at most 256 parameters", -1,
        )
      }
      for name, initial in params {
        guard initial is Number(value, ..) && @moondsp.is_finite(value) else {
          raise InvalidDescription(
            "Expected finite initial value for \{name}",
            -1,
          )
        }
        defaults[name] = value
        bindings[name] = []
      }
    }
    Some(_) =>
      raise InvalidDescription("Expected parameter declarations object", -1)
  }
  let names = FixedArray::make(nodes.length(), "")
  for index in 0..<nodes.length() {
    names[index] = "n\{index}"
  }
  let decoded = []
  for index, node in nodes {
    let graph_node = match node {
      { "type": String("oscillator"), "waveform": String(wave), .. } => {
        let waveform = match wave {
          "sine" => @moondsp.Waveform::Sine
          "saw" => @moondsp.Waveform::Saw
          "square" => @moondsp.Waveform::Square
          "triangle" => @moondsp.Waveform::Triangle
          _ => raise InvalidDescription("Unknown oscillator waveform", index)
        }
        @model.DspNode::oscillator(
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
        @model.DspNode::adsr(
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
              _ => raise InvalidDescription("Unknown biquad mode", index)
            }
          _ => raise InvalidDescription("Expected biquad mode", index)
        }
        @model.DspNode::biquad(
          input=graph_json_input(node, nodes.length(), index),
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
        @model.DspNode::gain(
          graph_json_input(node, nodes.length(), index),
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
        @model.DspNode::mul(
          graph_json_input_field(node, "input0", nodes.length(), index),
          graph_json_input_field(node, "input1", nodes.length(), index),
        )
      { "type": String("output"), .. } =>
        @model.DspNode::output(graph_json_input(node, nodes.length(), index))
      _ =>
        raise InvalidDescription(
          "Unknown or incomplete node description", index,
        )
    }
    if @model.invalid_param(graph_node) is Some((param, value)) {
      raise InvalidDescription(
        "Parameter \{param} value \{value} is outside its valid range",
        index,
      )
    }
    decoded.push(graph_node)
  }
  for name, targets in bindings {
    guard !targets.is_empty() else {
      raise InvalidDescription("Unused parameter \{name}", -1)
    }
  }
  match fields.get("gates") {
    None => ()
    Some(Object(names)) => {
      guard names.length() <= 64 else {
        raise InvalidDescription("A graph may declare at most 64 gates", -1)
      }
      for name, target in names {
        guard target is Number(index, ..) &&
          @moondsp.is_finite(index) &&
          index >= 0.0 &&
          index < nodes.length().to_double() &&
          @math.floor(index) == index else {
          raise InvalidDescription("Invalid gate target for \{name}", -1)
        }
        gates[name] = targets.length()
        targets.push(BrowserTarget::Gate(index.to_int()))
      }
    }
    Some(_) => raise InvalidDescription("Expected gate declarations object", -1)
  }
  (decoded, names)
}
