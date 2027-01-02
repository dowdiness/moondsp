///|
test "a mono reverb remembers 12.4 KB at 22,050 Hz and 27 KB at 48,000 Hz" {
  let bytes = (hz : Double) => {
    let { combs, allpasses, .. } = MonoReverb(SampleRate(hz))
    let lines = [..combs.iter().map(comb => comb.line), ..allpasses.iter()]
    lines.iter().fold(init=0, (sum, line) => sum + line.buffer.length()) * 4
  }
  // 558 + 639 + 711 + 809 + 278 + 113 samples.
  assert_eq(bytes(22050.0), 12432)
  // 1215 + 1390 + 1548 + 1760 + 605 + 245 samples.
  assert_eq(bytes(48000.0), 27052)
}
