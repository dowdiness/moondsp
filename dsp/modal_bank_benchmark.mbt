///|
/// A bank of so many modes, from 200 Hz up to 20,000 Hz.
fn bench_modes(count : Int32) -> FixedArray[ModeStep] raise {
  let rate = SampleRate(48000.0)
  FixedArray::makei(count, i => {
    let way = i.to_double() / count.to_double()
    ModeStep(hz=200.0 + 19800.0 * way, decay_seconds=3.0 - 2.5 * way, rate)
  })
}

///|
test "bench/modal/128_frames" (b : @bench.T) {
  for count in ([8, 16, 32, 64] : Array[Int32]) {
    let bank = ModalBank(bench_modes(count)[:])
    let block = AudioBuffer::filled(128)
    b.bench(name="\{count} modes", fn() {
      // So that it never falls silent.
      block.set(0, 0.5)
      bank.process_in_place(block.mut_view())
      b.keep(block)
    })
  }
}

///|
test "bench/modal/prepare" (b : @bench.T) {
  let rate = SampleRate(48000.0)
  let mut hz = 200.0
  b.bench(name="one step", fn() {
    hz = if hz > 20000.0 { 200.0 } else { hz + 1.0 }
    b.keep(
      ModeStep(hz~, decay_seconds=1.0, rate) catch {
        _ => abort("refused")
      },
    )
  })
}
