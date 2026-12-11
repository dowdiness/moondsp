///|
/// Recoverable failures of the host-independent patch engine.
#derive(Debug)
pub suberror PatchEngineError {
  InvalidConfiguration
  EngineClosed
  MountClosed
  CapacityExceeded
  InvalidHandle
  InvalidPatch(@graph.PatchCompileError)
  BufferSizeMismatch(expected~ : Int32, actual~ : Int32)
}

///|
pub extend PatchEngineError with @moonbitlang/core/debug.Debug::{to_repr}

///|
fn lifecycle_error(error : @lifecycle.LifecycleError) -> PatchEngineError {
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
/// An independent mono runtime whose mounted patches address controls by key
/// `K`. Mounting allocates; processing reuses buffers.
pub struct PatchEngine[K] {
  priv context : @dsp.DspContext
  priv raw : @lifecycle.Engine[@graph.AudioPatch[K]]
}

///|
/// A typed, engine-owned handle to a mounted `Patch[K]`, with no browser
/// binding surface.
pub struct MountedPatch[K] {
  priv raw : @lifecycle.Mount[@graph.AudioPatch[K]]
}

///|
pub fn[K] PatchEngine::PatchEngine(
  context : @dsp.DspContext,
  capacity~ : Int32 = 16,
) -> PatchEngine[K] raise PatchEngineError {
  let raw = @lifecycle.Engine::Engine(
    block_size=context.block_size(),
    (patch : @graph.AudioPatch[K]) => {
      patch.process()
      patch.left()
    },
    capacity~,
  ) catch {
    error => raise lifecycle_error(error)
  }
  { context, raw, }
}

///|
/// Compile and register a paused `Patch[K]`. First successful play seals
/// mounting.
pub fn[K] PatchEngine::mount(
  self : PatchEngine[K],
  patch : @graph.Patch[K],
) -> MountedPatch[K] raise PatchEngineError {
  self.raw.check_mount() catch {
    error => raise lifecycle_error(error)
  }
  let compiled = @graph.AudioPatch(patch, self.context, channels=Mono) catch {
    error => raise InvalidPatch(error)
  }
  let raw = self.raw.register(compiled) catch {
    error => raise lifecycle_error(error)
  }
  { raw, }
}

///|
pub fn[K] MountedPatch::play(
  self : MountedPatch[K],
) -> Unit raise PatchEngineError {
  self.raw.play() catch {
    error => raise lifecycle_error(error)
  }
}

///|
pub fn[K] MountedPatch::pause(
  self : MountedPatch[K],
) -> Unit raise PatchEngineError {
  self.raw.pause() catch {
    error => raise lifecycle_error(error)
  }
}

///|
/// Resolve `key` and set `value` on the mounted patch. Allocates nothing;
/// raises only when the mount or its engine is gone.
pub fn[K : Eq] MountedPatch::set(
  self : MountedPatch[K],
  key : K,
  value : Double,
) -> @graph.ControlStatus raise PatchEngineError {
  let patch = self.raw.graph() catch { error => raise lifecycle_error(error) }
  patch.set(key, value)
}

///|
/// Atomically check and apply `update`, addressed by the slots of the mounted
/// patch, or change nothing when a write is rejected. Returns `Applied` on
/// success, with details of rejections in `last_rejection()`. Raises only when
/// the mount or its engine is gone.
pub fn[K] MountedPatch::apply(
  self : MountedPatch[K],
  update : @graph.ControlUpdate[K],
) -> @graph.ControlStatus raise PatchEngineError {
  let patch = self.raw.graph() catch { error => raise lifecycle_error(error) }
  patch.apply(update)
}

///|
/// What the last write the mounted patch rejected was
/// (`@graph.AudioPatch::last_rejection`). Allocates. Raises only when the
/// mount or its engine is gone.
pub fn[K] MountedPatch::last_rejection(
  self : MountedPatch[K],
) -> @graph.PatchRejection[K]? raise PatchEngineError {
  let patch = self.raw.graph() catch { error => raise lifecycle_error(error) }
  patch.last_rejection()
}

///|
pub fn[K] MountedPatch::unmount(
  self : MountedPatch[K],
) -> Unit raise PatchEngineError {
  self.raw.unmount() catch {
    error => raise lifecycle_error(error)
  }
}

///|
pub fn[K] PatchEngine::process(
  self : PatchEngine[K],
  output : @dsp.AudioBuffer,
) -> Unit raise PatchEngineError {
  if self.raw.process(output) is Some(error) {
    raise lifecycle_error(error)
  }
}

///|
pub fn[K] PatchEngine::close(self : PatchEngine[K]) -> Unit {
  self.raw.close()
}
