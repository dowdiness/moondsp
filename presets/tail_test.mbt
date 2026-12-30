///|
/// The seconds from the end of a note of `length` to the last block that is within 75 dB
/// of the loudest.
fn heard_after(
  patch : @moondsp.Patch[@moondsp.PatchControl],
  length : Double,
  until : Double,
) -> Double raise {
  let hz = 24000.0
  let block = 240
  let runtime = @moondsp.PatchRuntime(
    patch,
    @moondsp.DspContext(sample_rate=@moondsp.SampleRate(hz), block_size=block),
  )
  ignore(runtime.set(Note, 57.0))
  ignore(runtime.set_gate(Gate, true))
  let peaks : Array[Double] = []
  let end = (length * hz / block.to_double()).to_int()
  let blocks = end + (until * hz / block.to_double()).to_int()
  for i in 0..<blocks {
    if i == end {
      ignore(runtime.set_gate(Gate, false))
    }
    ignore(runtime.process())
    let mut peak = 0.0
    for y in runtime.output().left {
      peak = peak.max(y.to_double().abs())
    }
    peaks.push(peak)
  }
  let floor = peaks.iter().fold(init=0.0, (x, y) => x.max(y)) * 0.000178
  let mut last = end
  for i, peak in peaks {
    if peak > floor {
      last = i + 1
    }
  }
  (last - end).max(0).to_double() * block.to_double() / hz
}

///|
test "no built-in sound is heard after its tail" {
  let sounds = @presets.standard()
  for instrument in sounds.catalog().instruments() {
    let sound = instrument.sound
    let patch = sounds.instrument(sound).patch()
    guard patch.tail(_ => None) is Some(tail) else {
      fail("\{sound.name()} does not know its end")
    }
    for length in [0.01, 1.0] {
      let heard = heard_after(patch, length, tail + 1.0)
      assert_true(heard <= tail + 0.01, msg=sound.name())
    }
  }
}
