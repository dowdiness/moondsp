///|
async test "Kalimba Garden's rewind is audible from its first step, and warned about when cut to nothing" {
  let source = @fs.read_text("examples/kalimba-garden.mini")
  assert_true(source.contains(".end(0.22)"))
  let rewind = (source : String) => {
    let render = rendered(source, @bank.files(), layers=true)
    let layer = render.layers
      .iter()
      .find_first(layer => layer.name() == "rewind")
      .unwrap()
    let plays = layer.sections.search_by(section => section.onsets > 0).unwrap()
    (layer.sections[plays], layer.silent, render.bpm)
  }
  let (level, silent, bpm) = rewind(source)
  let step = 4.0 * 60.0 / bpm * RATE.to_double() / 8.0
  assert_true(level.leading_silence.to_double() < step)
  assert_true(level.rms > 0.0003)
  assert_true(silent.is_empty())
  let (_, silent, _) = rewind(source.replace(old=".end(0.22)", new=""))
  assert_true(!silent.is_empty())
}
