///|
/// `signal + 0.6 * self.ago(time).lpf(1500)`, as an author writes an echo.
fn build_bench_echo(seconds : Double) -> Patch[Unit] raise {
  Patch::build(p => {
    let signal = p.input()
    p.feedback(past => {
      signal +
      past.ago(seconds, longest_s=seconds).lowpass(cutoff_hz=1500.0).gain(0.6)
    })
  })
}

///|
/// One ear of an echo. With 0.3 seconds a block is one run, with 0.0005 one of 24
/// samples, and with one sample there is nothing to save.
test "bench/process/echo" (b : @bench.T) {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  for seconds in [0.3, 0.0005, 0.00002] {
    let compiled = PatchRuntime(build_bench_echo(seconds), ctx)
    b.bench(name="echo/\{seconds}", fn() {
      compiled.process()
      b.keep(compiled.output().left()[0])
    })
  }
}
