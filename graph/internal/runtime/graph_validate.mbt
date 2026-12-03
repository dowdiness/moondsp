///|
fn passes_channels(node : DspNode) -> Bool {
  match node.kind() {
    Biquad | Delay | Clip | Output => true
    Gain => node.input1() < 0
    _ => false
  }
}

///|
fn produced_channels(node : DspNode, input : Channels) -> Channels {
  if node.kind() is Pan {
    Stereo
  } else if passes_channels(node) {
    input
  } else {
    Mono
  }
}

///|
fn needed_channels(
  node : DspNode,
  slot : Int32,
  output : Channels,
) -> Channels? {
  match node.kind() {
    Output => Some(output)
    StereoMixDown => Some(Stereo)
    _ if slot == 0 && passes_channels(node) => None
    _ => Some(Mono)
  }
}

///|
/// The channel count of node `index`, following the first input of every
/// node that passes its input's channel count on. Used for feedback inputs,
/// whose source comes later in topological order. A cycle of such nodes
/// carries no source signal and is mono.
fn followed_channels(nodes : FixedArray[DspNode], index : Int32) -> Channels {
  let mut current = index
  for _ in 0..<nodes.length() {
    let node = nodes[current]
    if node.kind() is Pan {
      return Stereo
    }
    guard passes_channels(node) && node.input0() >= 0 else { return Mono }
    current = node.input0()
  }
  Mono
}

///|
/// Infer each node's channel count over `nodes` in topological order, with
/// feedback inputs resolved from their sources. `order[i]` is the position of
/// `nodes[i]` before topological ordering, which `node_name` names; the node
/// first by that position whose input has the wrong channel count is reported.
fn infer_channels(
  nodes : FixedArray[DspNode],
  order : Array[Int32],
  back_edge_input0_source : FixedArray[Int32],
  back_edge_input1_source : FixedArray[Int32],
  output : Channels,
  node_name : (Int32) -> String,
) -> Result[FixedArray[Channels], GraphCompileError] {
  let channels = FixedArray::make(nodes.length(), Channels::Mono)
  let mut error : (Channels, Channels)? = None
  let mut error_position = nodes.length()
  for index in 0..<nodes.length() {
    let node = nodes[index]
    let mut first_input = Channels::Mono
    for slot in 0..<2 {
      let input = if slot == 0 { node.input0() } else { node.input1() }
      guard input >= 0 else { continue }
      let source = if slot == 0 {
        back_edge_input0_source[index]
      } else {
        back_edge_input1_source[index]
      }
      let got = if source >= 0 {
        followed_channels(nodes, source)
      } else {
        channels[input]
      }
      if slot == 0 {
        first_input = got
      }
      match needed_channels(node, slot, output) {
        Some(needed) if needed != got && order[index] < error_position => {
          error_position = order[index]
          error = Some((needed, got))
        }
        _ => ()
      }
    }
    channels[index] = produced_channels(node, first_input)
  }
  match error {
    Some((needed, got)) =>
      Err(WrongChannels(node_name(error_position), needed, got))
    None => Ok(channels)
  }
}

///|
/// The first feedback edge into or out of the output node, naming nodes by
/// their positions before topological ordering. Nothing reads the output.
fn output_feedback_error(
  nodes : FixedArray[DspNode],
  order : Array[Int32],
  feedback_edges : FixedArray[(Int32, Int32, Int32)],
  node_name : (Int32) -> String,
) -> GraphCompileError? {
  for edge in feedback_edges {
    if nodes[edge.0].kind() is Output || nodes[edge.1].kind() is Output {
      return Some(
        InvalidFeedbackEdge(
          node_name(order[edge.0]),
          node_name(order[edge.1]),
          edge.2,
        ),
      )
    }
  }
  None
}
