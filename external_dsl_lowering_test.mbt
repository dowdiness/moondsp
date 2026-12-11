///|
struct ExternalLoweredGraphFixture {
  document : @moondsp.Patch[Unit]
  bindings : Array[@moondsp.Binding[String]]
}

///|
#derive(Debug, Eq)
enum ExternalLoweringError {
  UnresolvedReference(String)
}

///|
fn valid_external_lowering_fixture() -> ExternalLoweredGraphFixture raise @moondsp.PatchError {
  {
    document: @moondsp.Patch([
      ("osc", @moondsp.Node::oscillator(@moondsp.Waveform::Sine, 440.0)),
      ("amp", @moondsp.Node::gain("osc", 0.3)),
      ("out", @moondsp.Node::output("amp")),
    ]),
    bindings: [
      @moondsp.Binding::param(
        key="freq",
        node="osc",
        param=@moondsp.NodeParam::Frequency,
      ),
      @moondsp.Binding::param(
        key="gain",
        node="amp",
        param=@moondsp.NodeParam::Gain,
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
  let template = fixture.document.with_controls(fixture.bindings)
  @debug.assert_eq(template.bindings().length(), 2)
  let compiled = @moondsp.AudioPatch(template, context)
  assert_true(
    compiled.apply(
      staged(key => compiled.control(key), key => compiled.gate_control(key), [
        ("freq", 660.0),
        ("gain", 0.25),
      ]),
    )
    is Applied,
  )
  compiled.process()
  assert_true(compiled.left().all(fn(sample) { sample.is_finite() }))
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
  let last_good = @moondsp.AudioPatch(
    keyed(
      @moondsp.Patch([
        ("constant", @moondsp.Node::constant(0.25)),
        ("out", @moondsp.Node::output("constant")),
      ]),
      [],
    ),
    context,
  )
  let current_template = @moondsp.Patch([
    ("osc", @moondsp.Node::oscillator(@moondsp.Waveform::Sine, 440.0)),
    (
      "lpf",
      @moondsp.Node::biquad(
        input="osc",
        mode=LowPass,
        cutoff_hz=30000.0,
        q=0.707,
      ),
    ),
    ("out", @moondsp.Node::output("lpf")),
  ])
  let template = keyed(current_template, [])
  match (Ok(@moondsp.AudioPatch(template, context)) catch { e => Err(e) }) {
    Err(@moondsp.PatchCompileError::InvalidParamValue(node, kind, param, value)) => {
      @debug.assert_eq(node, "lpf")
      @debug.assert_eq(kind, @moondsp.NodeKind::Biquad)
      @debug.assert_eq(param, @moondsp.NodeParam::Cutoff)
      @debug.assert_eq(value, 30000.0)
    }
    _ => fail("expected invalid generated graph to report InvalidParamValue")
  }
  last_good.process()
  @debug.assert_eq(last_good.left()[0], 0.25)
}
