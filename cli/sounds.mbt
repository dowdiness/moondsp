///|
let examples : Array[String] = [
  "Examples:", "  echo 'bpm(96); s(\"bd hh sd hh\").room(0.3) + note(\"c2 ~ g2 ~\").s(\"bass\").gain(0.4)' | moondsp -",
  "  moondsp song.mini -o song.wav -o notes.jsonl", "  moondsp loop.mini --loop --normalize -1 -o loop.wav",
  "", "A score can define a sound, whose inputs are then methods:", "  sound reed(pitch, open = 900) { output 0.3 * saw(pitch).lpf(open); } note(\"c3 g3\").s(\"reed\").open(\"400 2000\")",
  "", "More: docs/mini-notation.md, and for sounds docs/sound-notation.md, in", "https://github.com/dowdiness/moondsp",
  "", "The exit status is 2 for a refused score and 1 for any other failure.",
]

///|
fn instrument_lines() -> Array[String] {
  [
    "Drums and instruments, as in s(\"bd\") or note(\"c4 e4\").s(\"epiano\"):",
    ..@sound.Catalog::standard()
    .instruments()
    .iter()
    .map(each => {
      let description = each.description.unwrap_or("")
      "  \{each.sound.name().pad_end(13, ' ')}\{description}"
      .trim_end()
      .to_owned()
    }),
  ]
}

///|
/// The samples of a project hide the standard ones with their names.
fn Project::description(self : Project, sample : @sound.Sample) -> String {
  let name = sample.sound.name()
  match self.entries().iter().find_first(entry => entry.name == name) {
    Some({ root, .. }) => "recorded at \{root}"
    None => sample.description.unwrap_or("")
  }
}

///|
/// Each of `samples` by its line. One that cannot be read says so in its own.
async fn Project::listed(
  self : Project,
  title : String,
  samples : Iter[@sound.Sample],
) -> Array[String] {
  let rows = []
  for sample in samples {
    let heard = Ok(@render.measure(sample, name => self.read_sample(name))) catch {
      error => Err(explained(error))
    }
    rows.push((sample.sound.name(), self.description(sample), heard))
  }
  @render.sample_lines(title, rows)
}

///|
/// The author's samples, unless some of them cannot be used.
async fn Project::sample_lines(self : Project) -> Array[String] {
  guard self.manifest is Some({ path, entries: [_, ..] as entries, }) else {
    return []
  }
  let catalog = @check.add_samples(@sound.Catalog::standard(), entries) catch {
    error => raise self.explain(error)
  }
  let standard = @sound.Catalog::standard().samples()
  self.listed(
    "Your samples, from \{path}.",
    catalog.samples().iter().filter(sample => !standard.contains(sample)),
  )
}
