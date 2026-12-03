///|
/// Executable buffer-based DSP graph compiled from a `BoundTemplate`, its
/// controls addressed by key.
struct Dsp[K] {
  raw : @runtime.Dsp
  /// The bindings of the template it was compiled from.
  bindings : ControlBindingMap[K]
  slots : SlotTable[K]
  /// The value of each cell of that template, by cell index.
  cells : FixedArray[Double]
  /// Why the last control it refused was refused.
  rejection : Rejection[K]
}

///|
/// Executable terminal-stereo graph compiled from a `BoundTemplate`, its
/// controls addressed by key.
struct StereoDsp[K] {
  raw : @runtime.StereoDsp
  slots : SlotTable[K]
  cells : FixedArray[Double]
  rejection : Rejection[K]
}

///|
/// `raw`, compiled from a template with `bindings`, with its controls
/// addressed by `slots`, its cells `cells`, and no rejection yet.
fn[K] Dsp::of(
  raw : @runtime.Dsp,
  bindings : ControlBindingMap[K],
  slots : SlotTable[K],
  cells : FixedArray[Double],
) -> Dsp[K] {
  { raw, bindings, slots, cells, rejection: Rejection(slots), }
}

///|
fn[K] StereoDsp::of(
  raw : @runtime.StereoDsp,
  slots : SlotTable[K],
  cells : FixedArray[Double],
) -> StereoDsp[K] {
  { raw, slots, cells, rejection: Rejection(slots), }
}

///|
/// Number of non-finite samples replaced with 0.0 during the most recent
/// process() call. Returns 0 if output was clean.
pub fn[K] Dsp::last_sanitized_count(self : Dsp[K]) -> Int32 {
  self.raw.last_sanitized_count()
}

///|
pub fn[K] StereoDsp::last_sanitized_count(self : StereoDsp[K]) -> Int32 {
  self.raw.last_sanitized_count()
}

///|
/// True when the compiled graph contains feedback (back) edges that require
/// per-sample processing with self-registers.
pub fn[K] Dsp::has_feedback_edges(self : Dsp[K]) -> Bool {
  self.raw.has_feedback_edges()
}

///|
pub fn[K] StereoDsp::has_feedback_edges(self : StereoDsp[K]) -> Bool {
  self.raw.has_feedback_edges()
}

///|
/// Compile the graph of `template` into an executable mono graph, or raise
/// why its topology is rejected (no reachable `Output`, an invalid feedback
/// cycle, a stereo signal at the output).
pub fn[K] Dsp::compile(
  template : BoundTemplate[K],
  context : DspContext,
) -> Dsp[K] raise GraphCompileError {
  let raw = @runtime.Dsp::compile(template.graph.raw(), context) catch {
    error => raise graph_compile_error_from_runtime(error)
  }
  Dsp::of(
    raw,
    template.bindings,
    template.bindings.slots,
    template.bindings.initial_cells(),
  )
}

///|
/// Compile the graph of `template` into an executable terminal-stereo graph,
/// or raise why its topology is rejected.
pub fn[K] StereoDsp::compile(
  template : BoundTemplate[K],
  context : DspContext,
) -> StereoDsp[K] raise GraphCompileError {
  let raw = @runtime.StereoDsp::compile(template.graph.raw(), context) catch {
    error => raise graph_compile_error_from_runtime(error)
  }
  StereoDsp::of(raw, template.bindings.slots, template.bindings.initial_cells())
}
