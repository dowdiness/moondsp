///|
/// A tagless interpretation that builds a `GraphDocument`.
///
/// Each `GraphBuilder` value carries a mutable node array and the index
/// of the "current" node within that array.  Source nodes (`constant`,
/// `noise`, `adsr`) start a fresh array, unary ops append to the
/// existing array, and binary ops merge two arrays when they originate
/// from different sources.
pub struct GraphBuilder {
  priv nodes_ : Array[@model.DspNode]
  priv index : Int32
}

///|
/// The built graph, its nodes named `n0`, `n1`, ... in build order. Raises
/// `InvalidParamValue` for a parameter outside its domain, as
/// `GraphDocument::of` does.
pub fn GraphBuilder::document(
  self : GraphBuilder,
) -> GraphDocument raise GraphDocumentError {
  let names = FixedArray::makei(self.nodes_.length(), i => "n\{i}")
  for index, node in self.nodes_ {
    if @model.invalid_param(node) is Some((param, value)) {
      raise InvalidParamValue(
        names[index],
        graph_param_from_model(param),
        value,
      )
    }
  }
  { raw: @authoring.GraphDocument(names, self.nodes_.copy()), }
}

///|
/// Merge `source` nodes into `target`, remapping indices by the target
/// length.  Returns the offset applied (0 when arrays are identical).
fn merge_into(
  target : Array[@model.DspNode],
  source : Array[@model.DspNode],
) -> Int32 {
  if physical_equal(target, source) {
    return 0
  }
  let offset = target.length()
  for i = 0; i < source.length(); i = i + 1 {
    target.push(@model.map_node_inputs(source[i], input => input + offset))
  }
  offset
}

// ---------------------------------------------------------------------------
// ArithSym
// ---------------------------------------------------------------------------

///|
pub impl ArithSym for GraphBuilder with fn constant(v) -> GraphBuilder {
  { nodes_: [@model.DspNode::constant(v)], index: 0, }
}

///|
pub extend GraphBuilder with @dowdiness/moondsp/dsp.ArithSym::{
  constant,
  clip,
  mul,
  mix,
}

///|
pub impl ArithSym for GraphBuilder with fn mul(a, b) -> GraphBuilder {
  let b_offset = merge_into(a.nodes_, b.nodes_)
  let b_index = b.index + b_offset
  let idx = a.nodes_.length()
  a.nodes_.push(@model.DspNode::mul(a.index, b_index))
  { nodes_: a.nodes_, index: idx, }
}

///|
pub impl ArithSym for GraphBuilder with fn mix(a, b) -> GraphBuilder {
  let b_offset = merge_into(a.nodes_, b.nodes_)
  let b_index = b.index + b_offset
  let idx = a.nodes_.length()
  a.nodes_.push(@model.DspNode::mix(a.index, b_index))
  { nodes_: a.nodes_, index: idx, }
}

///|
pub impl ArithSym for GraphBuilder with fn clip(self, threshold) -> GraphBuilder {
  let idx = self.nodes_.length()
  self.nodes_.push(@model.DspNode::clip(self.index, threshold))
  { nodes_: self.nodes_, index: idx, }
}

// ---------------------------------------------------------------------------
// DspSym
// ---------------------------------------------------------------------------

///|
pub impl DspSym for GraphBuilder with fn oscillator(freq, waveform) -> GraphBuilder {
  let idx = freq.nodes_.length()
  freq.nodes_.push(@model.DspNode::oscillator_from(freq.index, waveform))
  { nodes_: freq.nodes_, index: idx, }
}

///|
pub extend GraphBuilder with @dowdiness/moondsp/dsp.DspSym::{
  noise,
  adsr,
  gain,
  output,
  oscillator,
}

///|
pub impl DspSym for GraphBuilder with fn noise(seed) -> GraphBuilder {
  { nodes_: [@model.DspNode::noise(seed)], index: 0, }
}

///|
pub impl DspSym for GraphBuilder with fn adsr(a, d, s, r) -> GraphBuilder {
  {
    nodes_: [@model.DspNode::adsr(attack=a, decay=d, sustain=s, release=r)],
    index: 0,
  }
}

///|
pub impl DspSym for GraphBuilder with fn gain(self, amount) -> GraphBuilder {
  let idx = self.nodes_.length()
  self.nodes_.push(@model.DspNode::gain(self.index, amount))
  { nodes_: self.nodes_, index: idx, }
}

///|
pub impl DspSym for GraphBuilder with fn output(self) -> GraphBuilder {
  let idx = self.nodes_.length()
  self.nodes_.push(@model.DspNode::output(self.index))
  { nodes_: self.nodes_, index: idx, }
}

// ---------------------------------------------------------------------------
// FilterSym
// ---------------------------------------------------------------------------

///|
pub impl FilterSym for GraphBuilder with fn biquad(self, mode, cutoff, q) -> GraphBuilder {
  let idx = self.nodes_.length()
  self.nodes_.push(
    @model.DspNode::biquad(input=self.index, mode~, cutoff_hz=cutoff, q~),
  )
  { nodes_: self.nodes_, index: idx, }
}

///|
pub extend GraphBuilder with @dowdiness/moondsp/dsp.FilterSym::{biquad}

// ---------------------------------------------------------------------------
// DelaySym
// ---------------------------------------------------------------------------

///|
pub impl DelaySym for GraphBuilder with fn delay(
  self,
  max_delay,
  delay,
  feedback,
) -> GraphBuilder {
  let idx = self.nodes_.length()
  self.nodes_.push(
    @model.DspNode::delay(input=self.index, max_delay~, delay~, feedback~),
  )
  { nodes_: self.nodes_, index: idx, }
}

///|
pub extend GraphBuilder with @dowdiness/moondsp/dsp.DelaySym::{delay}

// ---------------------------------------------------------------------------
// StereoSym
// ---------------------------------------------------------------------------

///|
pub impl StereoSym for GraphBuilder with fn pan(self, position) -> GraphBuilder {
  let idx = self.nodes_.length()
  self.nodes_.push(@model.DspNode::pan(self.index, position))
  { nodes_: self.nodes_, index: idx, }
}

///|
pub extend GraphBuilder with @dowdiness/moondsp/dsp.StereoSym::{
  pan,
  stereo_mixdown,
}

///|
pub impl StereoSym for GraphBuilder with fn stereo_mixdown(a) -> GraphBuilder {
  let idx = a.nodes_.length()
  a.nodes_.push(@model.DspNode::stereo_mixdown(a.index))
  { nodes_: a.nodes_, index: idx, }
}

// ---------------------------------------------------------------------------
// Replay bridge
// ---------------------------------------------------------------------------

///|
/// Rebuild `document` through the tagless API, enabling round-trip testing
/// (GraphBuilder -> document -> replay -> Eval). Returns `None` for an empty
/// document, a node that reads a later one (a feedback edge), or a sample
/// player, which the tagless API does not express.
pub fn[T : ArithSym + DspSym + FilterSym + DelaySym + StereoSym] replay(
  document : GraphDocument,
) -> T? {
  let nodes = document.raw.nodes()
  let len = nodes.length()
  if len == 0 {
    return None
  }
  let results : FixedArray[T?] = FixedArray::make(len, None)
  for i = 0; i < len; i = i + 1 {
    let value : T? = match nodes[i] {
      Constant(value~) => Some(@dsp.ArithSym::constant(value.val))
      OscillatorFrom(input~, waveform~) =>
        results[input].map(v => @dsp.DspSym::oscillator(v, waveform))
      Oscillator(waveform~, frequency~) =>
        Some(
          @dsp.DspSym::oscillator(
            @dsp.ArithSym::constant(frequency.val),
            waveform,
          ),
        )
      Noise(seed~) => Some(@dsp.DspSym::noise(seed))
      SamplePlayer(_) => None
      Adsr(attack~, decay~, sustain~, release~) =>
        Some(@dsp.DspSym::adsr(attack.val, decay.val, sustain.val, release.val))
      Biquad(input~, mode~, cutoff~, q~) =>
        results[input].map(v => {
          @dsp.FilterSym::biquad(v, mode, cutoff.val, q.val)
        })
      Delay(input~, max_delay~, delay_time~, feedback~) =>
        results[input].map(v => {
          @dsp.DelaySym::delay(v, max_delay, delay_time.val, feedback.val)
        })
      Gain(input~, amount~, ..) =>
        results[input].map(v => @dsp.DspSym::gain(v, amount.val))
      Mul(left~, right~) =>
        match (results[left], results[right]) {
          (Some(a), Some(b)) => Some(@dsp.ArithSym::mul(a, b))
          _ => None
        }
      Mix(left~, right~) =>
        match (results[left], results[right]) {
          (Some(a), Some(b)) => Some(@dsp.ArithSym::mix(a, b))
          _ => None
        }
      Clip(input~, threshold~) =>
        results[input].map(v => @dsp.ArithSym::clip(v, threshold.val))
      Output(input~) => results[input].map(v => @dsp.DspSym::output(v))
      Pan(input~, position~) =>
        results[input].map(v => @dsp.StereoSym::pan(v, position.val))
      StereoMixDown(input~) =>
        results[input].map(v => @dsp.StereoSym::stereo_mixdown(v))
    }
    match value {
      Some(v) => results[i] = Some(v)
      None => return None
    }
  }
  results[len - 1]
}

///|
/// `AnalyzedGraph::analyze(self.document())`.
pub fn GraphBuilder::analyze(
  self : GraphBuilder,
) -> AnalyzedGraph raise GraphDocumentError {
  AnalyzedGraph::analyze(self.document())
}
