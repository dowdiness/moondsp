///|
let examples : Array[String] = [
  "Examples:", "  echo 'bpm(96); s(\"bd hh sd hh\").room(0.3) + note(\"c2 ~ g2 ~\").s(\"bass\").gain(0.4)' | moondsp -",
  "  moondsp song.mini -o song.wav -o notes.jsonl", "  moondsp loop.mini --loop --normalize -1 -o loop.wav",
  "  moondsp song.mini --cycles 16..32", "  moondsp song.mini --compare old.mini",
  "", "A score can define a sound, whose inputs are then methods:", "  sound reed(pitch, open = 900) { output 0.3 * saw(pitch).lpf(open); } note(\"c3 g3\").s(\"reed\").open(\"400 2000\")",
  "", "More: docs/mini-notation.md, and for sounds docs/sound-notation.md, in", "https://github.com/dowdiness/moondsp",
  "", "The exit status is 2 for a refused score and 1 for any other failure.",
]

///|
fn instrument_lines() -> Array[String] {
  let rows = @palette.Catalog::standard()
    .instruments()
    .iter()
    .map(each => [each.sound.name(), each.description.unwrap_or("")])
    .collect()
  [
    "Drums and instruments, as in s(\"bd\") or note(\"c4 e4\").s(\"epiano\"):",
    ..@check.entries(rows),
  ]
}

///|
/// Each of `samples` by its line. One that cannot be read says so in its own.
async fn Project::listed(
  self : Project,
  title : String,
  samples : Iter[@palette.Sample],
) -> Array[String] {
  let rows = []
  for sample in samples {
    let heard = Ok(@render.measure(sample, name => self.read_sample(name))) catch {
      error => Err(explained(error))
    }
    rows.push((sample, heard))
  }
  @render.sample_lines(title, rows)
}

///|
/// The author's samples, unless some of them cannot be used.
async fn Project::sample_lines(self : Project) -> Array[String] {
  guard self.manifest is Some({ path, entries: [_, ..] as entries, }) else {
    return []
  }
  let catalog = @check.add_samples(@palette.Catalog::standard(), entries) catch {
    error => raise self.explain(error)
  }
  self.listed(
    "Your samples, from \{path}.",
    catalog.samples().iter().filter(sample => !sample.sound.is_built_in()),
  )
}
