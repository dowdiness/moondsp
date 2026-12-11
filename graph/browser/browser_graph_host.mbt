///|
// Primitive-only adapter boundary; no binding types escape this package.
// This file owns only one WASM instance's transport state. Graph lifecycle,
// capacity and mixing share the same internal lifecycle as GraphEngine.
const GRAPH_HOST_BLOCK_SIZE : Int32 = 128

///|
/// Parsed handle for a declared browser host target.
priv enum HostSlot {
  Param(@graph.ParamHandle[Int32])
  Gate(@graph.GateHandle[Int32])
}

///|
/// A mounted graph and its controls, keyed by binding index.
priv struct HostGraph {
  graph : @graph.AudioPatch[Int32]
  /// The slot of each declared target, by binding index.
  slots : FixedArray[HostSlot]
  /// The description index of each declared target's node, by binding index.
  nodes : FixedArray[Int32]
}

///|
fn HostGraph::process(self : HostGraph) -> ArrayView[Float] {
  self.graph.process()
  self.graph.left()
}

///|
let graph_host_engine : @ref.Ref[@lifecycle.Engine[HostGraph]?] = Ref(None)

///|
let graph_host_context : @ref.Ref[@moondsp.DspContext?] = Ref(None)

///|
let graph_host_handles : Map[Int32, @lifecycle.Mount[HostGraph]] = Map([])

///|
// 64 nodes × at most four parameter fields, followed by 64 gate actions.
const GRAPH_HOST_UPDATE_CAPACITY : Int32 = 320

///|
/// Numeric (binding index, value) writes staged for the next update.
/// Overflow poisons them until they are cleared.
priv struct PendingUpdate {
  targets : FixedArray[Int32]
  values : FixedArray[Double]
  mut count : Int32
  mut overflowed : Bool
}

///|
fn PendingUpdate::clear(self : PendingUpdate) -> Unit {
  self.count = 0
  self.overflowed = false
}

///|
let graph_host_pending : PendingUpdate = {
  targets: FixedArray::make(GRAPH_HOST_UPDATE_CAPACITY, 0),
  values: FixedArray::make(GRAPH_HOST_UPDATE_CAPACITY, 0.0),
  count: 0,
  overflowed: false,
}

///|
/// The pending writes, staged by the slots of the mount they update.
let graph_host_batch : @graph.ControlUpdate[Int32] = @graph.ControlUpdate(
  capacity=GRAPH_HOST_UPDATE_CAPACITY,
) catch {
  NegativeCapacity(_) => abort("the update capacity is not negative")
}

///|
let graph_host_bindings : @ref.Ref[String] = Ref("")

///|
let graph_host_next_handle : @ref.Ref[Int32] = Ref(1)

///|
const MAX_GRAPH_HOST_INPUT_CODE_UNITS : Int32 = 2097152

///|
let graph_host_input : StringBuilder = StringBuilder()

///|
let graph_host_input_length : @ref.Ref[Int32] = Ref(0)

///|
let graph_host_input_poisoned : @ref.Ref[Bool] = Ref(false)

///|
let graph_host_input_poison_reason : @ref.Ref[String] = Ref("")

///|
let graph_host_output : @moondsp.AudioBuffer = @moondsp.AudioBuffer::filled(
  GRAPH_HOST_BLOCK_SIZE,
)

///|
let graph_host_error : @ref.Ref[String] = Ref("")

///|
priv enum HostErrorCode {
  None
  InvalidState
  EngineClosed
  MountClosed
  MountRejected
  InvalidHandle
  ProcessorFailed
  InvalidControl
  InvalidGraph
}

///|
let graph_host_error_kind : @ref.Ref[HostErrorCode] = Ref(None)

///|
/// The description index of the node the last rejection names, or `None`.
let graph_host_error_node : @ref.Ref[Int32?] = Ref(None)

///|
fn graph_host_reject(
  code : HostErrorCode,
  message : String,
  node_index~ : Int32? = None,
) -> Bool {
  graph_host_error_kind.val = code
  graph_host_error_node.val = node_index
  graph_host_error.val = message
  false
}

///|
/// The description index of the node `target` names.
fn target_node_index(target : BrowserTarget) -> Int32 {
  match target {
    Param(index, _) | Gate(index) => index
  }
}

///|
/// `document`, its node at description index `i` named `names[i]`, compiled
/// with `targets` bound by their position in it, or why not, naming the
/// description index of the offending node.
fn compile_host_graph(
  document : @graph.Patch[Unit],
  names : FixedArray[String],
  targets : Array[BrowserTarget],
  context : @moondsp.DspContext,
) -> HostGraph raise GraphDecodeError {
  let bindings = targets.mapi((key, target) => {
    match target {
      Param(index, param) =>
        @graph.Binding::param(key~, node=names[index], param~)
      Gate(index) => @graph.Binding::gate(key~, node=names[index])
    }
  })
  let patch = document.with_controls(bindings) catch {
    error =>
      raise InvalidDescription(
        @debug.to_string(error),
        binding_error_node_index(error, names, targets),
      )
  }
  let graph = @graph.AudioPatch(patch, context, channels=Mono) catch {
    error =>
      raise InvalidDescription(
        @debug.to_string(error),
        graph_compile_error_node_index(error, names),
      )
  }
  {
    graph,
    slots: FixedArray::makei(targets.length(), key => {
      match targets[key] {
        Param(_, _) => HostSlot::Param(patch.control(key).unwrap())
        Gate(_) => HostSlot::Gate(patch.gate_control(key).unwrap())
      }
    }),
    nodes: FixedArray::makei(targets.length(), key => {
      target_node_index(targets[key])
    }),
  }
}

///|
/// The description index of the node a binding rejection names.
fn binding_error_node_index(
  error : @graph.PatchError,
  names : FixedArray[String],
  targets : Array[BrowserTarget],
) -> Int32? {
  match error {
    UnknownNode(_, name)
    | InvalidParamForNode(_, name, _)
    | DuplicateParamBinding(_, name, _)
    | OrphanBinding(_, name)
    | InvalidGateNode(_, name)
    | DuplicateGateBinding(_, name) => node_index(names, name)
    DuplicateValueBinding(binding, _)
    | InvalidValueRange(binding, _)
    | InvalidScale(binding) => Some(target_node_index(targets[binding]))
    _ => None
  }
}

///|
/// The authoring node a compile rejection names, or `None` for the whole
/// graph.
fn graph_compile_error_node_index(
  error : @graph.PatchCompileError,
  names : FixedArray[String],
) -> Int32? {
  match error {
    WrongChannels(name, _, _)
    | InvalidParamValue(name, _, _, _)
    | UnreachableNode(name)
    | InvalidFeedbackEdge(name, _, _) => node_index(names, name)
    MissingOutput | MultipleOutputs => None
  }
}

///|
/// Reject an update `graph` refused for `error`, naming the node of the
/// pending write it refused.
fn graph_host_batch_error(
  graph : HostGraph,
  status : @graph.ControlStatus,
) -> Bool {
  let (message, node_index) : (String, Int32?) = match status {
    Applied => return true
    CapacityExceeded => ("Update capacity exceeded", None)
    UnknownKey | UnknownHandle => ("Unknown control binding", None)
    InvalidParamValue | InvalidValue =>
      ("Parameter value is outside its valid range", refused_node(graph))
  }
  graph_host_reject(InvalidControl, message, node_index~)
}

///|
/// The description index of the node whose target refused the pending write
/// `graph` last refused, by its batch entry.
fn refused_node(graph : HostGraph) -> Int32? {
  guard graph.graph.refused_entry() is Some(entry) &&
    entry < graph_host_pending.count else {
    return None
  }
  Some(graph.nodes[graph_host_pending.targets[entry]])
}

///|
fn graph_host_engine_error(error : @lifecycle.LifecycleError) -> Bool {
  let code = match error {
    InvalidConfiguration => InvalidState
    EngineClosed => EngineClosed
    MountClosed => MountClosed
    CapacityExceeded => MountRejected
    InvalidHandle => InvalidHandle
    BufferSizeMismatch(..) => ProcessorFailed
  }
  graph_host_reject(code, @debug.to_string(error))
}

///|
pub fn graph_host_init(sample_rate : Double) -> Bool {
  guard graph_host_engine.val is None else {
    return graph_host_reject(InvalidState, "Engine already initialized")
  }
  let context = @moondsp.DspContext::DspContext(
    sample_rate=@moondsp.SampleRate(sample_rate),
    block_size=GRAPH_HOST_BLOCK_SIZE,
  ) catch {
    error => return graph_host_reject(InvalidState, @debug.to_string(error))
  }
  try {
    graph_host_engine.val = Some(
      @lifecycle.Engine::Engine(
        block_size=context.block_size(),
        HostGraph::process,
      ),
    )
    graph_host_context.val = Some(context)
    true
  } catch {
    error => graph_host_engine_error(error)
  }
}

///|
fn reset_graph_host_input() -> Unit {
  graph_host_input.reset()
  graph_host_input_length.val = 0
  graph_host_input_poisoned.val = false
  graph_host_input_poison_reason.val = ""
}

///|
pub fn graph_host_clear_input() -> Unit {
  reset_graph_host_input()
  graph_host_error.val = ""
  graph_host_error_kind.val = None
  graph_host_error_node.val = None
}

///|
/// The JS adapter sends Unicode scalar values, not UTF-16 code units.
pub fn graph_host_push_char(code : Int32) -> Unit {
  if graph_host_input_poisoned.val {
    return
  }
  guard code >= 0 && code <= 0x10FFFF && !(code >= 0xD800 && code <= 0xDFFF) else {
    graph_host_input_poisoned.val = true
    graph_host_input_poison_reason.val = "Graph input contains an invalid Unicode scalar value"
    return
  }
  let code_units : Int32 = if code > 0xFFFF { 2 } else { 1 }
  guard MAX_GRAPH_HOST_INPUT_CODE_UNITS - graph_host_input_length.val >=
    code_units else {
    graph_host_input_poisoned.val = true
    graph_host_input_poison_reason.val = "Graph input exceeds 2097152 UTF-16 code units"
    return
  }
  graph_host_input.write_char(code.unsafe_to_char())
  graph_host_input_length.val += code_units
}

///|
pub fn graph_host_mount() -> Int32 {
  guard graph_host_engine.val is Some(engine) else {
    let _ = graph_host_reject(InvalidState, "Engine not initialized")
    return 0
  }
  guard graph_host_next_handle.val < 2147483647 else {
    let _ = graph_host_reject(MountRejected, "Transport handle range exhausted")
    return 0
  }
  if graph_host_input_poisoned.val {
    let reason = graph_host_input_poison_reason.val
    reset_graph_host_input()
    let _ = graph_host_reject(InvalidGraph, reason)
    return 0
  }
  let text = graph_host_input.to_string()
  reset_graph_host_input()
  let bindings : Map[String, Array[Int32]] = Map([])
  let gates : Map[String, Int32] = Map([])
  let targets : Array[BrowserTarget] = []
  let (document, names) = decode_browser_graph(
    text,
    bindings~,
    gates~,
    targets~,
  ) catch {
    InvalidDescription(message, node_index) => {
      let _ = graph_host_reject(InvalidGraph, message, node_index~)
      return 0
    }
  }
  engine.check_mount() catch {
    error => {
      let _ = graph_host_engine_error(error)
      return 0
    }
  }
  guard graph_host_context.val is Some(context) else { return 0 }
  let compiled = compile_host_graph(document, names, targets, context) catch {
    InvalidDescription(message, node_index) => {
      let _ = graph_host_reject(InvalidGraph, message, node_index~)
      return 0
    }
  }
  try {
    let sound = engine.register(compiled)
    let params_json : Map[String, Json] = Map([])
    for name, ids in bindings {
      params_json[name] = Json::array(
        ids.map(id => Json::number(id.to_double())),
      )
    }
    let gates_json : Map[String, Json] = Map([])
    for name, id in gates {
      gates_json[name] = Json::number(id.to_double())
    }
    graph_host_bindings.val = Json::object(
      Map([
        ("params", Json::object(params_json)),
        ("gates", Json::object(gates_json)),
      ]),
    ).stringify()
    let handle = graph_host_next_handle.val
    graph_host_next_handle.val += 1
    graph_host_handles[handle] = sound
    handle
  } catch {
    error => {
      let _ = graph_host_engine_error(error)
      0
    }
  }
}

///|
/// Reset the fixed-capacity numeric batch. Overflow poisons it until reset.
pub fn graph_host_begin_update() -> Unit {
  graph_host_pending.clear()
  graph_host_error.val = ""
  graph_host_error_kind.val = None
  graph_host_error_node.val = None
}

///|
pub fn graph_host_push_update(target : Int32, value : Double) -> Bool {
  let pending = graph_host_pending
  guard pending.count < pending.targets.length() else {
    pending.overflowed = true
    return graph_host_reject(InvalidControl, "Update capacity exceeded")
  }
  pending.targets[pending.count] = target
  pending.values[pending.count] = value
  pending.count += 1
  true
}

///|
/// Validate and apply the numeric batch against this mount's bound targets.
pub fn graph_host_update(handle : Int32) -> Bool {
  // Unmount and close remove registry entries; nullable live projection keeps
  // the successful path free of raising-return Result boxes.
  guard graph_host_handles.get(handle) is Some(sound) &&
    sound.live_graph() is Some(graph) else {
    return graph_host_reject(InvalidHandle, "Invalid graph handle")
  }
  apply_pending(graph)
}

///|
/// Check the pending writes against `graph`'s bound targets, then apply them
/// in order, or reject the update and change nothing.
fn apply_pending(graph : HostGraph) -> Bool {
  let pending = graph_host_pending
  guard !pending.overflowed else {
    return graph_host_batch_error(graph, CapacityExceeded)
  }
  let batch = graph_host_batch
  batch.clear()
  for index in 0..<pending.count {
    let target = pending.targets[index]
    guard target >= 0 && target < graph.slots.length() else {
      // An earlier write's refusal comes first.
      let status = match graph.graph.check(batch) {
        Applied => @graph.ControlStatus::UnknownKey
        other => other
      }
      return graph_host_batch_error(graph, status)
    }
    let value = pending.values[index]
    match graph.slots[target] {
      Param(handle) => ignore(batch.set(handle, value))
      Gate(handle) =>
        if value == 1.0 {
          ignore(batch.gate_on(handle))
        } else if value == 0.0 {
          ignore(batch.gate_off(handle))
        } else {
          let status = graph.graph.check(batch)
          if !(status is Applied) {
            return graph_host_batch_error(graph, status)
          }
          return graph_host_reject(
            InvalidControl,
            "Gate value must be 0 or 1",
            node_index=Some(graph.nodes[target]),
          )
        }
    }
  }
  let status = graph.graph.apply(batch)
  if !(status is Applied) {
    return graph_host_batch_error(graph, status)
  }
  pending.clear()
  true
}

///|
/// Primitive transport commands; native MoonBit callers use handle methods.
pub fn graph_host_command(handle : Int32, command : Int32) -> Bool {
  guard graph_host_handles.get(handle) is Some(sound) else {
    return graph_host_reject(InvalidHandle, "Invalid transport handle")
  }
  try {
    match command {
      0 => sound.play()
      1 => sound.pause()
      2 => {
        sound.unmount()
        graph_host_handles.remove(handle)
      }
      _ => return graph_host_reject(InvalidHandle, "Unknown transport command")
    }
    true
  } catch {
    error => graph_host_engine_error(error)
  }
}

///|
pub fn graph_host_close() -> Unit {
  if graph_host_engine.val is Some(engine) {
    engine.close()
  }
  graph_host_handles.clear()
  reset_graph_host_input()
  graph_host_pending.clear()
  graph_host_bindings.val = ""
}

///|
pub fn graph_host_process(block_size : Int32) -> Bool {
  guard graph_host_engine.val is Some(engine) else {
    return graph_host_reject(InvalidState, "Engine not initialized")
  }
  guard block_size == GRAPH_HOST_BLOCK_SIZE else {
    return graph_host_reject(
      ProcessorFailed,
      "Unsupported render quantum: expected 128 frames",
    )
  }
  if engine.process(graph_host_output) is Some(error) {
    return graph_host_engine_error(error)
  }
  true
}

///|
pub fn graph_host_sample(index : Int32) -> Double {
  guard index >= 0 && index < GRAPH_HOST_BLOCK_SIZE else { return 0.0 }
  graph_host_output.get(index).to_double()
}

///|
pub fn graph_host_error_length() -> Int32 {
  graph_host_error.val.length()
}

///|
pub fn graph_host_error_char(index : Int32) -> Int32 {
  guard index >= 0 && index < graph_host_error.val.length() else { return 0 }
  graph_host_error.val[index].to_int()
}

///|
pub fn graph_host_error_code() -> Int32 {
  match graph_host_error_kind.val {
    None => 0
    InvalidState => 1
    EngineClosed => 2
    MountClosed => 3
    MountRejected => 4
    InvalidHandle => 5
    ProcessorFailed => 6
    InvalidControl => 7
    InvalidGraph => 8
  }
}

///|
/// The description index of the node the last rejection names; -1 when it
/// names none.
pub fn graph_host_error_node_index() -> Int32 {
  match graph_host_error_node.val {
    Some(index) => index
    None => -1
  }
}

///|
/// Mount-only result, read synchronously before another mount.
pub fn graph_host_bindings_length() -> Int32 {
  graph_host_bindings.val.length()
}

///|
pub fn graph_host_bindings_char(index : Int32) -> Int32 {
  guard index >= 0 && index < graph_host_bindings.val.length() else { return 0 }
  graph_host_bindings.val[index].to_int()
}
