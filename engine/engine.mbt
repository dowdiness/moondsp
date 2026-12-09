///|
/// Recoverable failures of the host-independent graph engine.
#derive(Debug)
pub suberror GraphEngineError {
  InvalidConfiguration
  EngineClosed
  MountClosed
  CapacityExceeded
  InvalidHandle
  InvalidGraph(@graph.PatchCompileError)
  BufferSizeMismatch(expected~ : Int32, actual~ : Int32)
}

///|
pub extend GraphEngineError with @moonbitlang/core/debug.Debug::{to_repr}

///|
fn lifecycle_error(error : @lifecycle.LifecycleError) -> GraphEngineError {
  match error {
    InvalidConfiguration => InvalidConfiguration
    EngineClosed => EngineClosed
    MountClosed => MountClosed
    CapacityExceeded => CapacityExceeded
    InvalidHandle => InvalidHandle
    BufferSizeMismatch(expected~, actual~) =>
      BufferSizeMismatch(expected~, actual~)
  }
}

///|
/// An independent mono runtime whose mounts address controls by key `K`.
/// Mounting allocates; processing reuses buffers.
pub struct GraphEngine[K] {
  priv context : @dsp.DspContext
  priv raw : @lifecycle.Engine[@graph.AudioPatch[K]]
}

///|
/// A typed, engine-owned capability, with no browser binding surface.
pub struct MountedGraph[K] {
  priv raw : @lifecycle.Mount[@graph.AudioPatch[K]]
}

///|
pub fn[K] GraphEngine::GraphEngine(
  context : @dsp.DspContext,
  capacity~ : Int32 = 16,
) -> GraphEngine[K] raise GraphEngineError {
  let raw = @lifecycle.Engine::Engine(
    context,
    (graph : @graph.AudioPatch[K], context) => {
      graph.process(context)
      graph.left()
    },
    capacity~,
  ) catch {
    error => raise lifecycle_error(error)
  }
  { context, raw, }
}

///|
/// Compile and register a paused graph. First successful play seals mounting.
pub fn[K] GraphEngine::mount(
  self : GraphEngine[K],
  template : @graph.BoundTemplate[K],
) -> MountedGraph[K] raise GraphEngineError {
  self.raw.check_mount() catch {
    error => raise lifecycle_error(error)
  }
  let compiled = @graph.AudioPatch::compile(
    template,
    self.context,
    channels=Mono,
  ) catch {
    error => raise InvalidGraph(error)
  }
  let raw = self.raw.register(compiled) catch {
    error => raise lifecycle_error(error)
  }
  { raw, }
}

///|
pub fn[K] MountedGraph::play(
  self : MountedGraph[K],
) -> Unit raise GraphEngineError {
  self.raw.play() catch {
    error => raise lifecycle_error(error)
  }
}

///|
pub fn[K] MountedGraph::pause(
  self : MountedGraph[K],
) -> Unit raise GraphEngineError {
  self.raw.pause() catch {
    error => raise lifecycle_error(error)
  }
}

///|
/// Set a staged batch, addressed by the slots of the mounted template, on the
/// mounted graph, or change nothing when the graph rejects a write: `None`
/// when applied, otherwise the graph's reason, with the details in
/// `last_rejection`. Raises only when the mount or its engine is gone.
pub fn[K] MountedGraph::apply(
  self : MountedGraph[K],
  batch : @graph.ControlUpdate[K],
) -> @graph.ControlStatus raise GraphEngineError {
  let graph = self.raw.graph() catch { error => raise lifecycle_error(error) }
  graph.apply(batch)
}

///|
/// What the last write the mounted graph rejected was
/// (`@graph.Dsp::last_rejection`). Allocates. Raises only when the mount or
/// its engine is gone.
pub fn[K] MountedGraph::last_rejection(
  self : MountedGraph[K],
) -> @graph.PatchRejection[K]? raise GraphEngineError {
  let graph = self.raw.graph() catch { error => raise lifecycle_error(error) }
  graph.last_rejection()
}

///|
pub fn[K] MountedGraph::unmount(
  self : MountedGraph[K],
) -> Unit raise GraphEngineError {
  self.raw.unmount() catch {
    error => raise lifecycle_error(error)
  }
}

///|
pub fn[K] GraphEngine::process(
  self : GraphEngine[K],
  output : @dsp.AudioBuffer,
) -> Unit raise GraphEngineError {
  if self.raw.process(output) is Some(error) {
    raise lifecycle_error(error)
  }
}

///|
pub fn[K] GraphEngine::close(self : GraphEngine[K]) -> Unit {
  self.raw.close()
}
