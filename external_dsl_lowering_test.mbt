///|
struct ExternalLoweredGraphFixture {
  document : @moondsp.GraphDocument
  bindings : Array[@moondsp.ControlBinding[String]]
}

///|
#derive(Debug, Eq)
enum ExternalLoweringError {
  UnresolvedReference(String)
}

///|
fn valid_external_lowering_fixture() -> ExternalLoweredGraphFixture raise @moondsp.GraphDocumentError {
  {
    document: @moondsp.GraphDocument::of([
      ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0)),
      ("amp", @moondsp.DspNode::gain("osc", 0.3)),
      ("out", @moondsp.DspNode::output("amp")),
    ]),
    bindings: [
      @moondsp.ControlBinding::graph(
        key="freq",
        node="osc",
        param=@moondsp.GraphParam::Frequency,
      ),
      @moondsp.ControlBinding::graph(
        key="gain",
        node="amp",
        param=@moondsp.GraphParam::Amount,
      ),
    ],
  }
}

///|
fn unresolved_external_reference_fixture() -> Result[
  ExternalLoweredGraphFixture,
  ExternalLoweringError,
] {
  // An external DSL should reject unresolved stable IDs before it creates a
  // graph document; MoonDsp cannot recover source spans or name-resolution
  // context from an unresolved reference.
  Err(ExternalLoweringError::UnresolvedReference("filter:missing"))
}

///|
test "external DSL lowering contract: generated graph compiles with bindings" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
  let fixture = valid_external_lowering_fixture()
  let template = @moondsp.AnalyzedGraph::analyze(fixture.document)
  let bindings = @moondsp.BoundTemplate::of(template, fixture.bindings)
    .unwrap()
    .bindings()
  let compiled = @moondsp.Dsp::compile(template, context).unwrap()
  let controls : Map[String, Double] = { "freq": 660.0, "gain": 0.25 }
  let resolved = bindings.resolve_controls(key => controls.get(key))
  @debug.assert_eq(resolved.length(), 2)
  compiled.apply_controls(resolved).unwrap()
  let output = @moondsp.AudioBuffer::filled(16)
  compiled.process(context, output)
  assert_true(output.all(fn(sample) { @moondsp.is_finite(sample) }))
}

///|
test "external DSL lowering contract: unresolved references reject before document creation" {
  match unresolved_external_reference_fixture() {
    Err(ExternalLoweringError::UnresolvedReference(id)) =>
      @debug.assert_eq(id, "filter:missing")
    Ok(_) => fail("expected external lowering to reject unresolved reference")
  }
}

///|
test "external DSL lowering contract: compile errors preserve last good runtime" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
  let last_good = @moondsp.Dsp::compile_result(
    @moondsp.AnalyzedGraph::analyze(
      @moondsp.GraphDocument::of([
        ("constant", @moondsp.DspNode::constant(0.25)),
        ("out", @moondsp.DspNode::output("constant")),
      ]),
    ),
    context,
  ).unwrap()
  let current_template = @moondsp.AnalyzedGraph::analyze(
    @moondsp.GraphDocument::of([
      ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0)),
      (
        "lpf",
        @moondsp.DspNode::biquad(
          input="osc",
          mode=LowPass,
          cutoff_hz=30000.0,
          q=0.707,
        ),
      ),
      ("out", @moondsp.DspNode::output("lpf")),
    ]),
  )
  match @moondsp.Dsp::compile_result(current_template, context) {
    Err(@moondsp.GraphCompileError::InvalidParamValue(node, kind, param, value)) => {
      @debug.assert_eq(node, "lpf")
      @debug.assert_eq(kind, @moondsp.DspNodeKind::Biquad)
      @debug.assert_eq(param, @moondsp.GraphParam::Cutoff)
      @debug.assert_eq(value, 30000.0)
    }
    _ => fail("expected invalid generated graph to report InvalidParamValue")
  }
  let output = @moondsp.AudioBuffer::filled(16)
  last_good.process(context, output)
  @debug.assert_eq(output.get(0), 0.25)
}
