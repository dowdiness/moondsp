///|
/// Checked topology and immutable initial parameters. Runtime state is never
/// retained here: each instantiation owns its nodes, buffers and DSP histories.
priv struct GraphProgram {
  sample_rate : @dsp.SampleRate
  block_size : Int32
  samples : @dsp.SampleStore
  nodes : FixedArray[@model.DspNode]
  /// Each node's inferred channel count.
  channels : FixedArray[Channels]
  names : FixedArray[String]
  index_map : FixedArray[Int32]
  feedback_edges : FixedArray[(Int32, Int32, Int32)]
  /// The source of each feedback edge, ascending, once each.
  taps : FixedArray[Int32]
}

///|
priv struct DspProgram(GraphProgram)

///|
priv struct StereoDspProgram(GraphProgram)

///|
fn DspProgram::instantiate(self : DspProgram) -> Dsp {
  Dsp(self.0.instantiate())
}

///|
fn StereoDspProgram::instantiate(self : StereoDspProgram) -> StereoDsp {
  StereoDsp(self.0.instantiate())
}
