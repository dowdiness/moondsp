///|
test "after a reset a bend and a hold have forgotten what they heard" {
  let shapes : Array[(@graph.Signal[Unit]) -> @graph.Signal[Unit]] = [
    noise => noise.warm(2.0),
    noise => noise.rate(7000.0),
  ]
  for shape in shapes {
    let runtime = @graph.PatchRuntime(
      @graph.Patch::build(p => shape(p.noise())),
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
}
