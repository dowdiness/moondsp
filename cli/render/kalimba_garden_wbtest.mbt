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
    (layer.sections[plays + 1], layer.silent)
  }
  // A silent part over the first step makes the report measure just that step.
  let step = "part(\"p4\", \"chops\"),"
  assert_true(source.contains(step))
  let source = source
    .replace(
      old="  section(\"seed\"",
      new="  section(\"step\", 1/8, silence()),\n  section(\"seed\"",
    )
    .replace(old=step, new="\{step}\n  part(\"step\", \"step\", 20),")
    .replace(old="part(\"p5\", \"bloom\")", new="part(\"p5\", \"bloom\", 28)")
  let (first, silent) = rewind(source)
  let frames = 4.0 * 60.0 / 84.0 * RATE.to_double() / 8.0
  assert_true((first.frames.to_double() - frames).abs() <= 1.0)
  assert_true(first.rms > 0.001)
  assert_true(silent.is_empty())
  let (_, silent) = rewind(source.replace(old=".end(0.22)", new=""))
  assert_true(!silent.is_empty())
}
