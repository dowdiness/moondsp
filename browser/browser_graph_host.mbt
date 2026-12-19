///|
// Primitive-only adapter boundary; no binding types escape this package.
// This file owns only one WASM instance's transport state. Graph lifecycle,
// capacity and mixing share the same internal lifecycle as GraphEngine.
const GRAPH_HOST_BLOCK_SIZE : Int32 = 128

///|
// 64 nodes × at most four parameter fields, followed by 64 gate actions.
const GRAPH_HOST_UPDATE_CAPACITY : Int32 = 320

///|
const MAX_GRAPH_HOST_INPUT_CODE_UNITS : Int32 = 2_097_152

///|
const INT32_MAX : Int32 = 2_147_483_647

///|
/// Parsed handle for a declared browser host target.
priv enum HostSlot {
  Param(@graph.ParamHandle[Int32])
  Gate(@graph.GateHandle[Int32])
}

///|
/// A mounted graph and its controls, keyed by binding index.
priv struct HostGraph {
  graph : @graph.PatchRuntime[Int32]
  /// The slot of each declared target, by binding index.
  slots : FixedArray[HostSlot]
  /// The description index of each declared target's node, by binding index.
  nodes : FixedArray[Int32]
}

///|
fn HostGraph::process(self : HostGraph) -> ArrayView[Float] {
  self.graph.process()
  self.graph.output().left()
}

///|
/// Transport state that exists only after `graph_host_init` succeeds.
priv struct InitializedHost {
  engine : @lifecycle.Engine[HostGraph]
  context : @moondsp.DspContext
  handles : Map[Int32, @lifecycle.Mount[HostGraph]]
  mut next_handle : Int32
}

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
/// Staging buffer for graph JSON pushed one Unicode scalar at a time.
/// `poison_reason` being `Some(reason)` freezes further appends until reset.
priv struct HostInputBuffer {
  buffer : StringBuilder
  mut length : Int32
  mut poison_reason : String?
}

///|
fn HostInputBuffer::reset(self : HostInputBuffer) -> Unit {
  self.buffer.reset()
  self.length = 0
  self.poison_reason = None
}

///|
fn HostInputBuffer::push_char(self : HostInputBuffer, code : Int32) -> Unit {
  guard self.poison_reason is None else { return }
  guard code.to_char() is Some(ch) else {
    self.poison_reason = Some(
      "Graph input contains an invalid Unicode scalar value",
    )
    return
  }
  let code_units = ch.utf16_len()
  guard MAX_GRAPH_HOST_INPUT_CODE_UNITS - self.length >= code_units else {
    self.poison_reason = Some("Graph input exceeds 2097152 UTF-16 code units")
    return
  }
  self.buffer.write_char(ch)
  self.length += code_units
}

///|
fn HostInputBuffer::take(self : HostInputBuffer) -> String raise HostError {
  defer self.reset()
  match self.poison_reason {
    Some(reason) =>
      raise HostError(code=InvalidGraph, message=reason, node_index=None)
    None => self.buffer.to_string()
  }
}

///|
priv enum HostErrorCode {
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
fn HostErrorCode::to_int32(self : HostErrorCode) -> Int32 {
  match self {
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
priv suberror HostError {
  HostError(code~ : HostErrorCode, message~ : String, node_index~ : Int32?)
}

///|
fn HostError::from_lifecycle(error : @lifecycle.LifecycleError) -> HostError {
  let code = match error {
    InvalidConfiguration => InvalidState
    EngineClosed => EngineClosed
    MountClosed => MountClosed
    CapacityExceeded => MountRejected
    InvalidHandle => InvalidHandle
    BufferSizeMismatch(..) => ProcessorFailed
  }
  HostError(code~, message=@debug.to_string(error), node_index=None)
}

///|
fn HostError::from_decode(error : GraphDecodeError) -> HostError {
  match error {
    InvalidDescription(message, node_index) =>
      HostError(code=InvalidGraph, message~, node_index~)
  }
}

///|
priv struct GraphHostState {
  mut runtime : InitializedHost?
  mut bindings : String
  input : HostInputBuffer
  pending : PendingUpdate
  batch : @graph.ControlBatch[Int32]
  output : @moondsp.AudioBuffer
  mut last_error : HostError?
}

///|
let graph_host : GraphHostState = {
  runtime: None,
  bindings: "",
  input: { buffer: StringBuilder(), length: 0, poison_reason: None, },
  pending: {
    targets: FixedArray::make(GRAPH_HOST_UPDATE_CAPACITY, 0),
    values: FixedArray::make(GRAPH_HOST_UPDATE_CAPACITY, 0.0),
    count: 0,
    overflowed: false,
  },
  batch: @graph.ControlBatch(capacity=GRAPH_HOST_UPDATE_CAPACITY) catch {
    NegativeCapacity(_) => abort("the update capacity is not negative")
  },
  output: @moondsp.AudioBuffer::filled(GRAPH_HOST_BLOCK_SIZE),
  last_error: None,
}

///|
fn graph_host_reject(
  code : HostErrorCode,
  message : String,
  node_index~ : Int32? = None,
) -> Bool {
  graph_host.last_error = Some(HostError(code~, message~, node_index~))
  false
}

///|
fn run_graph_host(action : () -> Unit raise HostError) -> Bool {
  try {
    action()
    true
  } catch {
    error => {
      graph_host.last_error = Some(error)
      false
    }
  }
}

///|
/// The description index of the node `target` names.
fn target_node_index(target : BrowserTarget) -> Int32 {
  match target {
    Param(index) | Gate(index) => index
  }
}

///|
/// Compile a decoded `patch` with its declared `targets`.
fn compile_host_graph(
  patch : @graph.Patch[Int32],
  targets : Array[BrowserTarget],
  context : @moondsp.DspContext,
) -> HostGraph raise GraphDecodeError {
  let graph = @graph.PatchRuntime(patch, context, channels=Mono) catch {
    error => raise InvalidDescription(@debug.to_string(error), None)
  }
  {
    graph,
    slots: FixedArray::makei(targets.length(), key => {
      match targets[key] {
        Param(_) => HostSlot::Param(patch.control(key).unwrap())
        Gate(_) => HostSlot::Gate(patch.gate_control(key).unwrap())
      }
    }),
    nodes: FixedArray::makei(targets.length(), key => {
      target_node_index(targets[key])
    }),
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
    InvalidParamValue =>
      ("Parameter value is outside its valid range", refused_node(graph))
  }
  graph_host_reject(InvalidControl, message, node_index~)
}

///|
/// The description index of the node whose target refused the pending write
/// `graph` last refused, by its batch entry.
fn refused_node(graph : HostGraph) -> Int32? {
  guard graph.graph.refused_entry() is Some(entry) &&
    entry < graph_host.pending.count else {
    return None
  }
  Some(graph.nodes[graph_host.pending.targets[entry]])
}

///|
fn init_host(sample_rate : Double) -> Unit raise HostError {
  guard graph_host.runtime is None else {
    raise HostError(
      code=InvalidState,
      message="Engine already initialized",
      node_index=None,
    )
  }
  let context = @moondsp.DspContext::DspContext(
    sample_rate=@moondsp.SampleRate(sample_rate),
    block_size=GRAPH_HOST_BLOCK_SIZE,
  ) catch {
    error =>
      raise HostError(
        code=InvalidState,
        message=@debug.to_string(error),
        node_index=None,
      )
  }
  let engine = @lifecycle.Engine::Engine(
    block_size=context.block_size(),
    HostGraph::process,
  ) catch {
    error => raise HostError::from_lifecycle(error)
  }
  graph_host.runtime = Some({
    engine,
    context,
    handles: Map([]),
    next_handle: 1,
  })
}

///|
#export_name("graph_host_init")
pub fn graph_host_init(sample_rate : Double) -> Bool {
  run_graph_host(() => init_host(sample_rate))
}

///|
#export_name("graph_host_clear_input")
pub fn graph_host_clear_input() -> Unit {
  graph_host.input.reset()
  graph_host.last_error = None
}

///|
/// The JS adapter sends Unicode scalar values, not UTF-16 code units.
#export_name("graph_host_push_char")
pub fn graph_host_push_char(code : Int32) -> Unit {
  graph_host.input.push_char(code)
}

///|
fn mount_graph() -> Int32 raise HostError {
  guard graph_host.runtime is Some(runtime) else {
    raise HostError(
      code=InvalidState,
      message="Engine not initialized",
      node_index=None,
    )
  }
  guard runtime.next_handle < INT32_MAX else {
    raise HostError(
      code=MountRejected,
      message="Transport handle range exhausted",
      node_index=None,
    )
  }
  let text = graph_host.input.take()
  let { patch, bindings, gates, targets, } = decode_browser_graph(text) catch {
    error => raise HostError::from_decode(error)
  }
  runtime.engine.check_mount() catch {
    error => raise HostError::from_lifecycle(error)
  }
  let compiled = compile_host_graph(patch, targets, runtime.context) catch {
    error => raise HostError::from_decode(error)
  }
  let sound = runtime.engine.register(compiled) catch {
    error => raise HostError::from_lifecycle(error)
  }
  graph_host.bindings = (
    { "params": ToJson::to_json(bindings), "gates": ToJson::to_json(gates) } :
    Json).stringify()
  let handle = runtime.next_handle
  runtime.next_handle += 1
  runtime.handles[handle] = sound
  handle
}

///|
#export_name("graph_host_mount")
pub fn graph_host_mount() -> Int32 {
  mount_graph() catch {
    error => {
      graph_host.last_error = Some(error)
      0
    }
  }
}

///|
/// Reset the fixed-capacity numeric batch. Overflow poisons it until reset.
#export_name("graph_host_begin_update")
pub fn graph_host_begin_update() -> Unit {
  graph_host.pending.clear()
  graph_host.last_error = None
}

///|
#export_name("graph_host_push_update")
pub fn graph_host_push_update(target : Int32, value : Double) -> Bool {
  let pending = graph_host.pending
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
#export_name("graph_host_update")
pub fn graph_host_update(handle : Int32) -> Bool {
  // Unmount and close remove registry entries; nullable live projection keeps
  // the successful path free of raising-return Result boxes.
  guard graph_host.runtime is Some(runtime) &&
    runtime.handles.get(handle) is Some(sound) &&
    sound.live_graph() is Some(graph) else {
    return graph_host_reject(InvalidHandle, "Invalid graph handle")
  }
  apply_pending(graph)
}

///|
/// Check the pending writes against `graph`'s bound targets, then apply them
/// in order, or reject the update and change nothing.
fn apply_pending(graph : HostGraph) -> Bool {
  let pending = graph_host.pending
  guard !pending.overflowed else {
    return graph_host_batch_error(graph, CapacityExceeded)
  }
  let batch = graph_host.batch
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
      Param(handle) => batch.set(handle, value)
      Gate(handle) =>
        if value == 1.0 {
          batch.gate_on(handle)
        } else if value == 0.0 {
          batch.gate_off(handle)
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
fn run_command(handle : Int32, command : Int32) -> Unit raise HostError {
  guard graph_host.runtime is Some(runtime) &&
    runtime.handles.get(handle) is Some(sound) else {
    raise HostError(
      code=InvalidHandle,
      message="Invalid transport handle",
      node_index=None,
    )
  }
  guard command >= 0 && command <= 2 else {
    raise HostError(
      code=InvalidHandle,
      message="Unknown transport command",
      node_index=None,
    )
  }
  try {
    match command {
      0 => sound.play()
      1 => sound.pause()
      _ => {
        sound.unmount()
        runtime.handles.remove(handle)
      }
    }
  } catch {
    error => raise HostError::from_lifecycle(error)
  }
}

///|
/// Primitive transport commands; native MoonBit callers use handle methods.
#export_name("graph_host_command")
pub fn graph_host_command(handle : Int32, command : Int32) -> Bool {
  run_graph_host(() => run_command(handle, command))
}

///|
#export_name("graph_host_close")
pub fn graph_host_close() -> Unit {
  if graph_host.runtime is Some(runtime) {
    runtime.engine.close()
    runtime.handles.clear()
  }
  graph_host.input.reset()
  graph_host.pending.clear()
  graph_host.bindings = ""
}

///|
#export_name("graph_host_process")
pub fn graph_host_process(block_size : Int32) -> Bool {
  guard graph_host.runtime is Some({ engine, .. }) else {
    return graph_host_reject(InvalidState, "Engine not initialized")
  }
  guard block_size == GRAPH_HOST_BLOCK_SIZE else {
    return graph_host_reject(
      ProcessorFailed,
      "Unsupported render quantum: expected 128 frames",
    )
  }
  if engine.process(graph_host.output) is Some(error) {
    graph_host.last_error = Some(HostError::from_lifecycle(error))
    return false
  }
  true
}

///|
#export_name("graph_host_sample")
pub fn graph_host_sample(index : Int32) -> Double {
  guard index >= 0 && index < GRAPH_HOST_BLOCK_SIZE else { return 0.0 }
  graph_host.output.get(index).to_double()
}

///|
#export_name("graph_host_error_length")
pub fn graph_host_error_length() -> Int32 {
  match graph_host.last_error {
    Some(HostError(message~, ..)) => message.length()
    None => 0
  }
}

///|
#export_name("graph_host_error_char")
pub fn graph_host_error_char(index : Int32) -> Int32 {
  match graph_host.last_error {
    Some(HostError(message~, ..)) =>
      message.get(index).map_or(0, UInt16::to_int)
    None => 0
  }
}

///|
#export_name("graph_host_error_code")
pub fn graph_host_error_code() -> Int32 {
  match graph_host.last_error {
    Some(HostError(code~, ..)) => code.to_int32()
    None => 0
  }
}

///|
/// The description index of the node the last rejection names; -1 when it
/// names none.
#export_name("graph_host_error_node_index")
pub fn graph_host_error_node_index() -> Int32 {
  match graph_host.last_error {
    Some(HostError(node_index=Some(index), ..)) => index
    _ => -1
  }
}

///|
/// Mount-only result, read synchronously before another mount.
#export_name("graph_host_bindings_length")
pub fn graph_host_bindings_length() -> Int32 {
  graph_host.bindings.length()
}

///|
#export_name("graph_host_bindings_char")
pub fn graph_host_bindings_char(index : Int32) -> Int32 {
  graph_host.bindings.get(index).map_or(0, UInt16::to_int)
}
