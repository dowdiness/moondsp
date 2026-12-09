///|
/// Executable buffer-based DSP patch compiled from a `Patch` (or
/// `BoundTemplate`), its controls addressed by key.
struct AudioPatch[K] {
  raw : @runtime.CompiledGraph
  /// The bindings of the template it was compiled from.
  bindings : ControlBindingMap[K]
  slots : SlotTable[K]
  /// The value of each cell of that template, by cell index.
  cells : FixedArray[Double]
  /// Why the last control it refused was refused.
  rejection : Rejection[K]
}

///|
/// `raw`, compiled from a template with `bindings`, with its controls
/// addressed by `slots`, its cells `cells`, and no rejection yet.
fn[K] AudioPatch::of(
  raw : @runtime.CompiledGraph,
  bindings : ControlBindingMap[K],
  slots : SlotTable[K],
  cells : FixedArray[Double],
) -> AudioPatch[K] {
  { raw, bindings, slots, cells, rejection: Rejection(slots), }
}

///|
/// Compile `patch` into a standalone executable `AudioPatch[K]` for `context`.
/// Given `channels`, an output with another channel count is rejected; omitted,
/// the output's channel count is inferred.
pub fn[K] AudioPatch::AudioPatch(
  patch : Patch[K],
  context : DspContext,
  channels? : Channels,
) -> AudioPatch[K] raise PatchCompileError {
  AudioPatch::compile(patch.template, context, channels?)
}

///|
/// Number of non-finite samples replaced with 0.0 during the most recent
/// process() call. Returns 0 if output was clean.
pub fn[K] AudioPatch::last_sanitized_count(self : AudioPatch[K]) -> Int32 {
  self.raw.last_sanitized_count()
}

///|
/// True when the compiled patch has a cycle, whose nodes render sample by
/// sample.
pub fn[K] AudioPatch::has_feedback_edges(self : AudioPatch[K]) -> Bool {
  self.raw.has_feedback_edges()
}

///|
/// The output's channel count.
pub fn[K] AudioPatch::channels(self : AudioPatch[K]) -> Channels {
  self.raw.channels()
}

///|
/// Compile the graph of `template` into an executable `AudioPatch[K]`, or
/// raise why its topology is rejected (no reachable `Output`, an invalid
/// feedback cycle, an input with the wrong channel count). Given `channels`,
/// an output with another channel count is rejected; omitted, the output's
/// channel count is inferred.
pub fn[K] AudioPatch::compile(
  template : BoundTemplate[K],
  context : DspContext,
  channels? : Channels,
) -> AudioPatch[K] raise PatchCompileError {
  let raw = @runtime.CompiledGraph::compile(
    template.graph.raw(),
    context,
    channels?,
  )
  AudioPatch::of(
    raw,
    template.bindings,
    template.bindings.slots,
    template.bindings.initial_cells(),
  )
}
