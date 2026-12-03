///|
/// Executable buffer-based DSP graph compiled from a `BoundTemplate`, its
/// controls addressed by key.
struct Dsp[K] {
  raw : @runtime.Dsp
  template : BoundTemplate[K]
}

///|
/// Executable terminal-stereo graph compiled from a `BoundTemplate`, its
/// controls addressed by key.
struct StereoDsp[K] {
  raw : @runtime.StereoDsp
  template : BoundTemplate[K]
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
/// Compile the graph of `template` into an executable mono graph; `None`
/// when its topology is rejected (no reachable `Output`, an invalid feedback
/// cycle, a stereo signal at the output).
pub fn[K] Dsp::compile(
  template : BoundTemplate[K],
  context : DspContext,
) -> Dsp[K]? {
  @runtime.Dsp::compile(template.graph.raw(), context).map(raw => {
    raw,
    template,
  })
}

///|
/// Compile the graph of `template` into an executable terminal-stereo graph;
/// `None` when its topology is rejected.
pub fn[K] StereoDsp::compile(
  template : BoundTemplate[K],
  context : DspContext,
) -> StereoDsp[K]? {
  @runtime.StereoDsp::compile(template.graph.raw(), context).map(raw => {
    raw,
    template,
  })
}
