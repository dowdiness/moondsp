///|
/// Recoverable failures of the host-independent patch mixer.
#derive(Debug)
pub suberror PatchMixerError {
  InvalidConfiguration
  MixerClosed
  MountClosed
  CapacityExceeded
  InvalidHandle
  InvalidPatch(@graph.PatchCompileError)
  BufferSizeMismatch(expected~ : Int32, actual~ : Int32)
}

///|
pub extend PatchMixerError with @moonbitlang/core/debug.Debug::{to_repr}

///|
fn lifecycle_error(error : @lifecycle.LifecycleError) -> PatchMixerError {
  match error {
    InvalidConfiguration => InvalidConfiguration
    EngineClosed => MixerClosed
    MountClosed => MountClosed
    CapacityExceeded => CapacityExceeded
    InvalidHandle => InvalidHandle
    BufferSizeMismatch(expected~, actual~) =>
      BufferSizeMismatch(expected~, actual~)
  }
}

///|
/// An independent mono mixer whose mounted patches address controls by key
/// `K`. Mounting allocates; processing reuses buffers.
pub struct PatchMixer[K] {
  priv context : @dsp.DspContext
  priv raw : @lifecycle.Engine[@graph.PatchRuntime[K]]
}

///|
/// A typed, mixer-owned handle to a mounted `Patch[K]`, with no browser
/// binding surface.
pub struct MountedPatch[K] {
  priv raw : @lifecycle.Mount[@graph.PatchRuntime[K]]
}

///|
pub fn[K] PatchMixer::PatchMixer(
  context : @dsp.DspContext,
  capacity~ : Int32 = 16,
) -> PatchMixer[K] raise PatchMixerError {
  let raw = @lifecycle.Engine::Engine(
    block_size=context.block_size(),
    (patch : @graph.PatchRuntime[K]) => {
      patch.process()
      patch.output().left()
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
pub fn[K] PatchMixer::mount(
  self : PatchMixer[K],
  patch : @graph.Patch[K],
) -> MountedPatch[K] raise PatchMixerError {
  self.raw.check_mount() catch {
    error => raise lifecycle_error(error)
  }
  let compiled = @graph.PatchRuntime(patch, self.context, channels=Mono) catch {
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
) -> Unit raise PatchMixerError {
  self.raw.play() catch {
    error => raise lifecycle_error(error)
  }
}

///|
pub fn[K] MountedPatch::pause(
  self : MountedPatch[K],
) -> Unit raise PatchMixerError {
  self.raw.pause() catch {
    error => raise lifecycle_error(error)
  }
}

///|
/// Resolve `key` and set `value` on the mounted patch. Allocates nothing;
/// raises only when the mount or its mixer is gone.
pub fn[K : Eq] MountedPatch::set(
  self : MountedPatch[K],
  key : K,
  value : Double,
) -> @graph.ControlStatus raise PatchMixerError {
  let patch = self.raw.graph() catch { error => raise lifecycle_error(error) }
  patch.set(key, value)
}

///|
/// Atomically check and apply `update`, addressed by the slots of the mounted
/// patch, or change nothing when a write is rejected. Returns `Applied` on
/// success, with details of rejections in `last_rejection()`. Raises only when
/// the mount or its mixer is gone.
pub fn[K] MountedPatch::apply(
  self : MountedPatch[K],
  update : @graph.ControlUpdate[K],
) -> @graph.ControlStatus raise PatchMixerError {
  let patch = self.raw.graph() catch { error => raise lifecycle_error(error) }
  patch.apply(update)
}

///|
/// What the last write the mounted patch rejected was
/// (`@graph.PatchRuntime::last_rejection`). Allocates. Raises only when the
/// mount or its mixer is gone.
pub fn[K] MountedPatch::last_rejection(
  self : MountedPatch[K],
) -> @graph.PatchRejection[K]? raise PatchMixerError {
  let patch = self.raw.graph() catch { error => raise lifecycle_error(error) }
  patch.last_rejection()
}

///|
pub fn[K] MountedPatch::unmount(
  self : MountedPatch[K],
) -> Unit raise PatchMixerError {
  self.raw.unmount() catch {
    error => raise lifecycle_error(error)
  }
}

///|
pub fn[K] PatchMixer::process(
  self : PatchMixer[K],
  output : @dsp.AudioBuffer,
) -> Unit raise PatchMixerError {
  if self.raw.process(output) is Some(error) {
    raise lifecycle_error(error)
  }
}

///|
pub fn[K] PatchMixer::close(self : PatchMixer[K]) -> Unit {
  self.raw.close()
}
