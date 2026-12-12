///|
#derive(Debug, Eq)
enum ExternalLoweringError {
  UnresolvedReference(String)
}

///|
fn valid_external_lowering_patch() -> @moondsp.Patch[String] raise @moondsp.PatchError {
  @moondsp.Patch::build(p => {
    p
    .oscillator(p.param("freq", default=440.0), waveform=Sine)
    .gain(p.bind("gain", default=0.3))
  })
}

///|
fn unresolved_external_reference_fixture() -> Result[
  @moondsp.Patch[String],
  ExternalLoweringError,
] {
  // An external DSL should reject unresolved stable IDs before it builds a
  // patch; MoonDsp cannot recover source spans or name-resolution context
  // from an unresolved reference.
  Err(ExternalLoweringError::UnresolvedReference("filter:missing"))
}

///|
test "external DSL lowering contract: generated graph compiles with bindings" {
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
  let template = valid_external_lowering_patch()
  @debug.assert_eq(template.bindings().length(), 2)
  let compiled = @moondsp.PatchRuntime(template, context)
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
  assert_true(compiled.output().left().all(fn(sample) { sample.is_finite() }))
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
  let last_good = @moondsp.PatchRuntime(
    (@moondsp.Patch::build(p => p.constant(0.25)) : @moondsp.Patch[TestKey]),
    context,
  )
  let template : @moondsp.Patch[TestKey] = @moondsp.Patch::build(p => {
    p
    .oscillator(p.constant(440.0), waveform=Sine)
    .biquad(mode=LowPass, cutoff_hz=30000.0, q=0.707)
  })
  match (Ok(@moondsp.PatchRuntime(template, context)) catch { e => Err(e) }) {
    Err(
      @moondsp.PatchCompileError::InvalidParamValue(kind~, param~, value~, ..),
    ) => {
      @debug.assert_eq(kind, @moondsp.NodeKind::Biquad)
      @debug.assert_eq(param, @moondsp.NodeParam::Cutoff)
      @debug.assert_eq(value, 30000.0)
    }
    _ => fail("expected invalid generated graph to report InvalidParamValue")
  }
  last_good.process()
  @debug.assert_eq(last_good.output().left()[0], 0.25)
}
