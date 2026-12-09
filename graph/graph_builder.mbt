///|
/// A tagless interpretation that builds a `GraphDocument`: a node reading the
/// builders it was made from. Building never changes those builders, and a
/// builder read by several others is one node of their document.
pub struct GraphBuilder {
  priv node : @model.DspNode[GraphBuilder]
}

///|
/// A builder `document` is walking, and its next input to visit.
priv struct BuilderVisit {
  builder : GraphBuilder
  inputs : Array[GraphBuilder]
  mut next : Int32
}

///|
fn BuilderVisit::BuilderVisit(builder : GraphBuilder) -> BuilderVisit {
  { builder, inputs: builder.node.inputs(), next: 0, }
}

///|
/// The name `document` gives `builder`, once it is among `finished`.
fn finished_name(
  finished : Array[GraphBuilder],
  builder : GraphBuilder,
) -> String? {
  finished
  .search_by(done => physical_equal(done, builder))
  .map(index => "n\{index}")
}

///|
/// The built graph: each builder this one reaches, once, after its inputs,
/// in a depth-first walk reading inputs in order, named `n0`, `n1`, ... in
/// that order. Raises `InvalidParamValue` for a parameter outside its
/// domain, as `GraphDocument::of` does.
fn GraphBuilder::document(
  self : GraphBuilder,
) -> GraphDocument raise PatchError {
  let finished : Array[GraphBuilder] = []
  let entries : Array[(String, Node)] = []
  let walk = [BuilderVisit(self)]
  while walk.last() is Some(visit) {
    if visit.next < visit.inputs.length() {
      let input = visit.inputs[visit.next]
      visit.next += 1
      if finished_name(finished, input) is None {
        walk.push(BuilderVisit(input))
      }
    } else {
      ignore(walk.pop())
      let node = @model.map_node_inputs(visit.builder.node, input => {
        finished_name(finished, input).unwrap()
      })
      entries.push(("n\{finished.length()}", { node, }))
      finished.push(visit.builder)
    }
  }
  GraphDocument::of(entries)
}

// ---------------------------------------------------------------------------
// ArithSym
// ---------------------------------------------------------------------------

///|
pub impl ArithSym for GraphBuilder with fn constant(v) -> GraphBuilder {
  { node: @model.DspNode::constant(v), }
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
  { node: @model.DspNode::mul(a, b), }
}

///|
pub impl ArithSym for GraphBuilder with fn mix(a, b) -> GraphBuilder {
  { node: @model.DspNode::mix(a, b), }
}

///|
pub impl ArithSym for GraphBuilder with fn clip(self, threshold) -> GraphBuilder {
  { node: @model.DspNode::clip(self, threshold), }
}

// ---------------------------------------------------------------------------
// DspSym
// ---------------------------------------------------------------------------

///|
pub impl DspSym for GraphBuilder with fn oscillator(freq, waveform) -> GraphBuilder {
  { node: @model.DspNode::oscillator_from(freq, waveform), }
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
  { node: @model.DspNode::noise(seed), }
}

///|
pub impl DspSym for GraphBuilder with fn adsr(a, d, s, r) -> GraphBuilder {
  { node: @model.DspNode::adsr(attack=a, decay=d, sustain=s, release=r), }
}

///|
pub impl DspSym for GraphBuilder with fn gain(self, amount) -> GraphBuilder {
  { node: @model.DspNode::gain(self, amount), }
}

///|
pub impl DspSym for GraphBuilder with fn output(self) -> GraphBuilder {
  { node: @model.DspNode::output(self), }
}

// ---------------------------------------------------------------------------
// FilterSym
// ---------------------------------------------------------------------------

///|
pub impl FilterSym for GraphBuilder with fn biquad(self, mode, cutoff, q) -> GraphBuilder {
  { node: @model.DspNode::biquad(input=self, mode~, cutoff_hz=cutoff, q~), }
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
  { node: @model.DspNode::delay(input=self, max_delay~, delay~, feedback~), }
}

///|
pub extend GraphBuilder with @dowdiness/moondsp/dsp.DelaySym::{delay}

// ---------------------------------------------------------------------------
// StereoSym
// ---------------------------------------------------------------------------

///|
pub impl StereoSym for GraphBuilder with fn pan(self, position) -> GraphBuilder {
  { node: @model.DspNode::pan(self, position), }
}

///|
pub extend GraphBuilder with @dowdiness/moondsp/dsp.StereoSym::{
  pan,
  stereo_mixdown,
}

///|
pub impl StereoSym for GraphBuilder with fn stereo_mixdown(a) -> GraphBuilder {
  { node: @model.DspNode::stereo_mixdown(a), }
}

// ---------------------------------------------------------------------------
// Replay bridge
// ---------------------------------------------------------------------------

///|
/// The entry of `document` named `root`, rebuilt through the tagless API,
/// enabling round-trip testing (GraphBuilder -> document -> replay -> Eval).
/// Entries are rebuilt in authoring order. Returns `None` when no entry is
/// named `root`, or when `root` reaches a node that reads a later entry (a
/// feedback edge), a sample player, an oscillator with a phase input or an
/// envelope gain, which the tagless API does not express.
pub fn[K, T : ArithSym + DspSym + FilterSym + DelaySym + StereoSym] replay(
  patch : Patch[K],
  root~ : String,
) -> T? {
  let results : Map[String, T?] = Map([])
  let read = (input : String) => results.get(input).bind(value => value)
  for name, node in patch.document.entries {
    let value : T? = match node {
      Constant(value~) => Some(@dsp.ArithSym::constant(value))
      OscillatorFrom(input~, waveform~, phase=None) =>
        read(input).map(v => @dsp.DspSym::oscillator(v, waveform))
      OscillatorFrom(phase=Some(_), ..) => None
      Oscillator(waveform~, frequency~) =>
        Some(
          @dsp.DspSym::oscillator(@dsp.ArithSym::constant(frequency), waveform),
        )
      Noise(seed~) => Some(@dsp.DspSym::noise(seed))
      SamplePlayer(_) => None
      Adsr(attack~, decay~, sustain~, release~) =>
        Some(@dsp.DspSym::adsr(attack, decay, sustain, release))
      Biquad(input~, mode~, cutoff~, q~) =>
        read(input).map(v => @dsp.FilterSym::biquad(v, mode, cutoff, q))
      Delay(input~, max_delay~, delay_time~, feedback~) =>
        read(input).map(v => {
          @dsp.DelaySym::delay(v, max_delay, delay_time, feedback)
        })
      Gain(envelope=Some(_), ..) => None
      Gain(input~, envelope=None, amount~) =>
        read(input).map(v => @dsp.DspSym::gain(v, amount))
      Mul(left~, right~) =>
        match (read(left), read(right)) {
          (Some(a), Some(b)) => Some(@dsp.ArithSym::mul(a, b))
          _ => None
        }
      Mix(left~, right~) =>
        match (read(left), read(right)) {
          (Some(a), Some(b)) => Some(@dsp.ArithSym::mix(a, b))
          _ => None
        }
      Clip(input~, threshold~) =>
        read(input).map(v => @dsp.ArithSym::clip(v, threshold))
      Output(input~) => read(input).map(v => @dsp.DspSym::output(v))
      Pan(input~, position~) =>
        read(input).map(v => @dsp.StereoSym::pan(v, position))
      StereoMixDown(input~) =>
        read(input).map(v => @dsp.StereoSym::stereo_mixdown(v))
    }
    if name == root {
      return value
    }
    results[name] = value
  }
  None
}

///|
/// Materialize this tagless builder into an immutable `Patch[Unit]`.
pub fn GraphBuilder::patch(self : GraphBuilder) -> Patch[Unit] raise PatchError {
  let document = self.document()
  let analyzed = AnalyzedGraph::analyze(document)
  let template = BoundTemplate::of(analyzed, [])
  { document, template, }
}
