///|
/// The input whose channel count `node` passes on, if it passes one on.
fn passed_input(node : DspNode[Int32]) -> Int32? {
  match node {
    Biquad(input~, ..)
    | BiquadFrom(input~, ..)
    | Delay(input~, ..)
    | Clip(input~, ..)
    | Output(input~)
    | Mix(left=input, ..)
    | Gain(input~, ..) => Some(input)
    _ => None
  }
}

///|
/// The channel count input `slot` of `node` needs, if any; `output` is the
/// output's required count, if any.
fn needed_channels(
  node : DspNode[Int32],
  slot : Int32,
  self_channels : Channels,
  output : Channels?,
) -> Channels? {
  match node {
    Output(_) => output
    StereoMixDown(_) => Some(Stereo)
    Mix(_) if slot == 1 => Some(self_channels)
    _ if slot == 0 && passed_input(node) is Some(_) => None
    _ => Some(Mono)
  }
}

///|
/// The channel count of node `index`, kept in `channels` once `marks[index]`
/// is 2; `marks[index]` is 1 while it is being found. A cycle of nodes that
/// pass their input's channel count on carries no source signal and is mono.
fn node_channels(
  nodes : FixedArray[DspNode[Int32]],
  channels : FixedArray[Channels],
  marks : FixedArray[Int32],
  index : Int32,
) -> Channels {
  match marks[index] {
    0 => ()
    1 => return Mono
    _ => return channels[index]
  }
  marks[index] = 1
  let node = nodes[index]
  let found = match passed_input(node) {
    Some(input) => node_channels(nodes, channels, marks, input)
    None =>
      match node {
        Pan(_) | SamplePlayer(_) => Stereo
        ExternalInput(channels~) => channels
        _ => Mono
      }
  }
  channels[index] = found
  marks[index] = 2
  found
}

///|
/// Infer each node's channel count over `nodes` in topological order.
/// `order[i]` is the position of `nodes[i]` before topological ordering,
/// which `node_name` names; the node first by that position whose input has
/// the wrong channel count is reported.
fn infer_channels(
  nodes : FixedArray[DspNode[Int32]],
  order : Array[Int32],
  output : Channels?,
  node_id : (Int32) -> Int32,
) -> FixedArray[Channels] raise PatchCompileError {
  let channels = FixedArray::make(nodes.length(), Channels::Mono)
  let marks = FixedArray::make(nodes.length(), 0)
  let mut error : (Channels, Channels)? = None
  let mut error_position = nodes.length()
  for index, node in nodes {
    let self_channels = node_channels(nodes, channels, marks, index)
    for slot, input in node.inputs() {
      let got = node_channels(nodes, channels, marks, input)
      match needed_channels(node, slot, self_channels, output) {
        Some(needed) if needed != got && order[index] < error_position => {
          error_position = order[index]
          error = Some((needed, got))
        }
        _ => ()
      }
    }
  }
  match error {
    Some((needed, got)) =>
      raise WrongChannels(
        node=node_id(error_position),
        expected=needed,
        actual=got,
      )
    None => channels
  }
}

///|
/// The first feedback edge into or out of the output node, naming nodes by
/// their positions before topological ordering. Nothing reads the output.
fn output_feedback_error(
  nodes : FixedArray[DspNode[Int32]],
  order : Array[Int32],
  feedback_edges : FixedArray[(Int32, Int32, InputSlot)],
  node_id : (Int32) -> Int32,
) -> PatchCompileError? {
  for (from, to, slot) in feedback_edges {
    if nodes[from].kind() is Output || nodes[to].kind() is Output {
      return Some(
        InvalidFeedbackEdge(
          from=node_id(order[from]),
          to=node_id(order[to]),
          slot~,
        ),
      )
    }
  }
  None
}
