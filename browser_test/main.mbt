///|
/// Peak magnitude of one block from `[osc(Sine, 440Hz), adsr(0.005, 0.005, 0.5, 0.05),
/// mul(0,1), output(2)]` with gate_on fired. Proves that `Node::mul` in a
/// wasm-gc release build produces non-trivial audio — counter-evidence to the
/// former "Mul wasm-gc bug" memory. Returns -1.0 if compile fails.
#export_name("mul_adsr_peak")
pub fn mul_adsr_peak(sample_rate : Double, block_size : Int32) -> Double {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(sample_rate),
    block_size~,
  ) catch {
    _ => return -1.0
  }
  let patch = try! @moondsp.Patch::build(b => {
    let osc = b.sine(b.constant(440.0))
    let env = b.adsr(
      gate=b.gate("env"),
      attack=0.005,
      decay=0.005,
      sustain=0.5,
      release=0.05,
    )
    osc * env
  })
  let graph = @moondsp.PatchRuntime(patch, ctx, channels=Mono) catch {
    _ => return -1.0
  }
  guard graph.set_gate("env", true) is Applied else { return -1.0 }
  graph.process()
  let buf = graph.output().left()
  let mut best : Float = 0.0
  for i in 0..<block_size {
    let s = buf[i].abs()
    if s > best {
      best = s
    }
  }
  best.to_double()
}
