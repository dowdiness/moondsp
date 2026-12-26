///|
async test "Kalimba Garden's rewind is audible from its first step, and warned about when cut to nothing" {
  let source = @fs.read_text("examples/kalimba-garden.mini")
  assert_true(source.contains(".end(0.22)"))
  let rewind = (source : String) => {
    let render = rendered(source, layers=true)
    let layer = render.layers
      .iter()
      .find_first(layer => layer.name == "rewind")
      .unwrap()
    let plays = layer.sections.search_by(level => level is Some(_)).unwrap()
    (layer.sections[plays + 1].unwrap(), layer.silent)
  }
  // A muted part over the first step makes the report measure just that step.
  let step = "part(\"p4\", \"chops\"),"
  assert_true(source.contains(step))
  let source = source
    .replace(
      old="  section(\"seed\"",
      new="  section(\"step\", 1/8, rewind.gain(0)),\n  section(\"seed\"",
    )
    .replace(old=step, new="\{step}\n  part(\"step\", \"step\", 20),")
    .replace(old="part(\"p5\", \"bloom\")", new="part(\"p5\", \"bloom\", 28)")
  let (first, silent) = rewind(source)
  let frames = 4.0 * 60.0 / 84.0 * RATE.to_double() / 8.0
  assert_true((first.frames.to_double() - frames).abs() <= 1.0)
  assert_true(first.rms > 0.001)
  assert_eq(silent.map(run => run.unwrap().part.name), ["step"])
  let (_, silent) = rewind(source.replace(old=".end(0.22)", new=""))
  assert_eq(silent.map(run => run.unwrap().part.name), ["p4", "step"])
}
