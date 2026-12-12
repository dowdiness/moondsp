///|
test "editor preview handoff: stages topology replacement and parameter update" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
  let initial : @moondsp.Patch[TestKey] = @moondsp.Patch::build(p => {
    p
    .oscillator(p.constant(440.0), waveform=Sine)
    .gain(0.3, bind=@moondsp.ParamBind(Param("gain", @moondsp.NodeParam::Gain)))
  })
  let preview = @moondsp.PatchRuntime(initial, ctx)

  let replacement : @moondsp.Patch[TestKey] = @moondsp.Patch::build(p => {
    p
    .oscillator(p.constant(440.0), waveform=Sine)
    .gain(0.3, bind=@moondsp.ParamBind(Param("gain", @moondsp.NodeParam::Gain)))
    .clip(0.75)
  })
  @debug.assert_eq(replacement.bindings().length(), 1)

  preview.swap(replacement, crossfade_samples=16)

  // Parameter-only UI edits address a bound key and are applied as controls,
  // not as graph recompiles. Because a hot-swap is pending, the runtime
  // checks and applies this batch to both graphs transactionally.
  assert_true(preview.set(Param("gain", Gain), 0.2) is Applied)

  preview.process()
  assert_true(preview.output().left().all(fn(sample) { sample.is_finite() }))
}

///|
test "editor preview handoff: failed candidate preserves last good runtime" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
  let last_good = @moondsp.PatchRuntime(
    (@moondsp.Patch::build(p => p.constant(0.25)) : @moondsp.Patch[TestKey]),
    ctx,
  )
  let candidate : @moondsp.Patch[TestKey] = @moondsp.Patch::build(p => {
    p
    .oscillator(p.constant(440.0), waveform=Sine)
    .biquad(mode=LowPass, cutoff_hz=30000.0, q=0.707)
  })

  match (Ok(@moondsp.PatchRuntime(candidate, ctx)) catch { e => Err(e) }) {
    Err(@moondsp.PatchCompileError::InvalidParamValue(_, kind, param, value)) => {
      @debug.assert_eq(kind, @moondsp.NodeKind::Biquad)
      @debug.assert_eq(param, @moondsp.NodeParam::Cutoff)
      @debug.assert_eq(value, 30000.0)
    }
    _ => fail("expected invalid preview candidate to report InvalidParamValue")
  }

  // The failed candidate must not replace the previous preview runtime.
  last_good.process()
  @debug.assert_eq(last_good.output().left()[0], 0.25)
}
