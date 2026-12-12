///|
/// Seam contract for the one canonical authoring->runtime crossing, ADR-0010.
///
/// `Patch::build` analyzes once and the resulting `Patch` is reusable and
/// immutable: optimization runs once per patch, and the same value can be
/// compiled repeatedly into independent audio instances.
test "seam contract: one Patch compiles into independent deterministic graphs" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=64,
  )
  let patch : @graph.Patch[Unit] = @graph.Patch::build(p => {
    p
    .oscillator(p.constant(220.0), waveform=Saw)
    .lowpass(cutoff_hz=1000.0, q=0.707)
  })
  let compiled_a = @graph.PatchRuntime(patch, context)
  let compiled_b = @graph.PatchRuntime(patch, context)
  let out_a = compiled_a.output().left()
  let out_b = compiled_b.output().left()
  compiled_a.process()
  compiled_b.process()
  assert_true(buffers_identical(out_a, out_b, 64))
  let all_finite = for s in 0..<64 {
    if !out_a[s].is_finite() {
      break false
    }
  } nobreak {
    true
  }
  assert_true(all_finite)
}

///|
/// Stereo compilation needs a stereo output. Reusing the patch must
/// still construct independent histories for every stereo instance.
test "seam contract: one Patch compiles into independent deterministic stereo graphs" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=64,
  )
  let patch : @graph.Patch[Unit] = @graph.Patch::build_stereo(p => {
    p
    .oscillator(p.constant(220.0), waveform=Saw)
    .lowpass(cutoff_hz=1000.0, q=0.707)
    .pan(PAN_CENTER)
  })
  let compiled_a = @graph.PatchRuntime(patch, context)
  let compiled_b = @graph.PatchRuntime(patch, context)
  let left_a = compiled_a.output().left()
  let right_a = compiled_a.output().right()
  let left_b = compiled_b.output().left()
  let right_b = compiled_b.output().right()
  compiled_a.process()
  compiled_b.process()
  assert_true(buffers_identical(left_a, left_b, 64))
  assert_true(buffers_identical(right_a, right_b, 64))
  let all_finite = for s in 0..<64 {
    if !left_a[s].is_finite() || !right_a[s].is_finite() {
      break false
    }
  } nobreak {
    true
  }
  assert_true(all_finite)
}
