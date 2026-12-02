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
/// The built graph, its nodes named `n0`, `n1`, ... in build order.
pub fn GraphBuilder::document(self : GraphBuilder) -> GraphDocument {
  let names = FixedArray::makei(self.nodes_.length(), i => "n\{i}")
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
    target.push(remap_node_by_offset(source[i], offset))
  }
  offset
}

///|
/// Create a copy of `node` with `input0` and `input1` shifted by `offset`.
/// Inputs that are `-1` (meaning "no input") are left unchanged.
fn remap_node_by_offset(
  node : @model.DspNode,
  offset : Int32,
) -> @model.DspNode {
  @model.node_with_offset_inputs(node, offset)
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
    nodes_: [
      @model.DspNode::adsr(attack_ms=a, decay_ms=d, sustain=s, release_ms=r),
    ],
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
  max_samples,
  delay_samples,
  feedback,
) -> GraphBuilder {
  let idx = self.nodes_.length()
  self.nodes_.push(
    @model.DspNode::delay(
      input=self.index,
      max_delay_samples=max_samples,
      delay_samples~,
      feedback~,
    ),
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
  stereo_clip,
  pan,
  stereo_gain,
  stereo_mixdown,
  stereo_output,
}

///|
pub impl StereoSym for GraphBuilder with fn stereo_gain(self, amount) -> GraphBuilder {
  let idx = self.nodes_.length()
  self.nodes_.push(@model.DspNode::stereo_gain(input=self.index, amount~))
  { nodes_: self.nodes_, index: idx, }
}

///|
pub impl StereoSym for GraphBuilder with fn stereo_clip(self, threshold) -> GraphBuilder {
  let idx = self.nodes_.length()
  self.nodes_.push(@model.DspNode::stereo_clip(input=self.index, threshold~))
  { nodes_: self.nodes_, index: idx, }
}

///|
pub impl StereoSym for GraphBuilder with fn stereo_mixdown(a) -> GraphBuilder {
  let idx = a.nodes_.length()
  a.nodes_.push(@model.DspNode::stereo_mixdown(a.index))
  { nodes_: a.nodes_, index: idx, }
}

///|
pub impl StereoSym for GraphBuilder with fn stereo_output(a) -> GraphBuilder {
  let idx = a.nodes_.length()
  a.nodes_.push(@model.DspNode::stereo_output(a.index))
  { nodes_: a.nodes_, index: idx, }
}

// ---------------------------------------------------------------------------
// StereoFilterSym
// ---------------------------------------------------------------------------

///|
pub impl StereoFilterSym for GraphBuilder with fn stereo_biquad(
  self,
  mode,
  cutoff,
  q,
) -> GraphBuilder {
  let idx = self.nodes_.length()
  self.nodes_.push(
    @model.DspNode::stereo_biquad(input=self.index, mode~, cutoff_hz=cutoff, q~),
  )
  { nodes_: self.nodes_, index: idx, }
}

///|
pub extend GraphBuilder with @dowdiness/moondsp/dsp.StereoFilterSym::{
  stereo_biquad,
}

// ---------------------------------------------------------------------------
// StereoDelaySym
// ---------------------------------------------------------------------------

///|
pub impl StereoDelaySym for GraphBuilder with fn stereo_delay(
  self,
  max_samples,
  delay_samples,
  feedback,
) -> GraphBuilder {
  let idx = self.nodes_.length()
  self.nodes_.push(
    @model.DspNode::stereo_delay(
      input=self.index,
      max_delay_samples=max_samples,
      delay_samples~,
      feedback~,
    ),
  )
  { nodes_: self.nodes_, index: idx, }
}

///|
pub extend GraphBuilder with @dowdiness/moondsp/dsp.StereoDelaySym::{
  stereo_delay,
}

// ---------------------------------------------------------------------------
// Replay bridge
// ---------------------------------------------------------------------------

///|
/// Rebuild `document` through the tagless API, enabling round-trip testing
/// (GraphBuilder -> document -> replay -> Eval). Returns `None` for an empty
/// document, a node that reads a later one (a feedback edge), or a sample
/// player, which the tagless API does not express.
pub fn[
  T : ArithSym + DspSym + FilterSym + DelaySym + StereoSym + StereoFilterSym + StereoDelaySym,
] replay(
  document : GraphDocument,
) -> T? {
  let nodes = document.raw.nodes()
  let len = nodes.length()
  if len == 0 {
    return None
  }
  let results : FixedArray[T?] = FixedArray::make(len, None)
  for i = 0; i < len; i = i + 1 {
    let node = nodes[i]
    let value : T? = match node.kind() {
      Constant => Some(@dsp.ArithSym::constant(node.value0()))
      Oscillator =>
        if node.input0() >= 0 {
          match replay_get_result(results, node.input0()) {
            Some(v) => Some(@dsp.DspSym::oscillator(v, node.waveform()))
            None => None
          }
        } else {
          Some(
            @dsp.DspSym::oscillator(
              @dsp.ArithSym::constant(node.value0()),
              node.waveform(),
            ),
          )
        }
      Noise => Some(@dsp.DspSym::noise(node.seed()))
      SamplePlayer => None
      Adsr =>
        Some(
          @dsp.DspSym::adsr(
            node.value0(),
            node.value1(),
            node.value2(),
            node.value3(),
          ),
        )
      Biquad =>
        match replay_get_result(results, node.input0()) {
          Some(v) =>
            Some(
              @dsp.FilterSym::biquad(
                v,
                node.filter_mode(),
                node.value0(),
                node.value1(),
              ),
            )
          None => None
        }
      Delay =>
        match replay_get_result(results, node.input0()) {
          Some(v) =>
            Some(
              @dsp.DelaySym::delay(
                v,
                node.delay_max_samples(),
                node.delay_samples(),
                node.value0(),
              ),
            )
          None => None
        }
      Gain =>
        match replay_get_result(results, node.input0()) {
          Some(v) => Some(@dsp.DspSym::gain(v, node.value0()))
          None => None
        }
      Mul =>
        match
          (
            replay_get_result(results, node.input0()),
            replay_get_result(results, node.input1()),
          ) {
          (Some(a), Some(b)) => Some(@dsp.ArithSym::mul(a, b))
          _ => None
        }
      Mix =>
        match
          (
            replay_get_result(results, node.input0()),
            replay_get_result(results, node.input1()),
          ) {
          (Some(a), Some(b)) => Some(@dsp.ArithSym::mix(a, b))
          _ => None
        }
      Clip =>
        match replay_get_result(results, node.input0()) {
          Some(v) => Some(@dsp.ArithSym::clip(v, node.value0()))
          None => None
        }
      Output =>
        match replay_get_result(results, node.input0()) {
          Some(v) => Some(@dsp.DspSym::output(v))
          None => None
        }
      Pan =>
        match replay_get_result(results, node.input0()) {
          Some(v) => Some(@dsp.StereoSym::pan(v, node.value0()))
          None => None
        }
      StereoGain =>
        match replay_get_result(results, node.input0()) {
          Some(v) => Some(@dsp.StereoSym::stereo_gain(v, node.value0()))
          None => None
        }
      StereoClip =>
        match replay_get_result(results, node.input0()) {
          Some(v) => Some(@dsp.StereoSym::stereo_clip(v, node.value0()))
          None => None
        }
      StereoBiquad =>
        match replay_get_result(results, node.input0()) {
          Some(v) =>
            Some(
              @dsp.StereoFilterSym::stereo_biquad(
                v,
                node.filter_mode(),
                node.value0(),
                node.value1(),
              ),
            )
          None => None
        }
      StereoDelay =>
        match replay_get_result(results, node.input0()) {
          Some(v) =>
            Some(
              @dsp.StereoDelaySym::stereo_delay(
                v,
                node.delay_max_samples(),
                node.delay_samples(),
                node.value0(),
              ),
            )
          None => None
        }
      StereoMixDown =>
        match replay_get_result(results, node.input0()) {
          Some(v) => Some(@dsp.StereoSym::stereo_mixdown(v))
          None => None
        }
      StereoOutput =>
        match replay_get_result(results, node.input0()) {
          Some(v) => Some(@dsp.StereoSym::stereo_output(v))
          None => None
        }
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
pub fn GraphBuilder::analyze(self : GraphBuilder) -> AnalyzedGraph {
  AnalyzedGraph::analyze(self.document())
}

///|
/// Safely access a replay result by index, returning None for out-of-bounds
/// or missing results.
fn[T] replay_get_result(results : FixedArray[T?], index : Int32) -> T? {
  if index >= 0 && index < results.length() {
    results[index]
  } else {
    None
  }
}
