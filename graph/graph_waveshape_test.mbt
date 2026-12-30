///|
test "after a reset a bend has forgotten the last sample" {
  let runtime = @graph.PatchRuntime(
    @graph.Patch::build((p : @graph.PatchBuilder[Unit]) => p.noise().warm(2.0)),
    @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=16),
  )
  let block = () => {
    ignore(runtime.process())
    runtime.output().left.to_owned()
  }
  let first = block()
  assert_true(block() != first)
  runtime.reset()
  assert_eq(block(), first)
}
