///|
const SCHEMA : Int32 = 1

///|
fn seconds(frames : Int32) -> Double {
  frames.to_double() / RATE.to_double()
}

///|
fn level_json(level : Double) -> Json {
  match dbfs(level) {
    Some(db) => Json::number(db)
    None => Json::null()
  }
}

///|
fn Stats::to_json(self : Stats) -> Json {
  {
    "peak_dbfs": level_json(self.peak),
    "rms_dbfs": level_json(self.rms),
    "clipped": Json::number(self.clipped.to_double()),
    "leading_silence": Json::number(seconds(self.leading_silence)),
    "brightness_hz": match self.brightness {
      Some(hz) => Json::number(hz)
      None => Json::null()
    },
    "onsets": Json::number(self.onsets.to_double()),
    "notes_per_second": Json::number(self.notes_per_second(RATE)),
  }
}

///|
fn kind_name(kind : @player.ScoreKind) -> String {
  match kind {
    Pattern => "pattern"
    Song => "song"
  }
}

///|
pub fn Rendering::to_json(
  self : Rendering,
  path~ : String,
  out~ : String?,
) -> Json {
  {
    "schema": Json::number(SCHEMA.to_double()),
    "command": "render",
    "path": Json::string(path),
    "out": match out {
      Some(out) => Json::string(out)
      None => Json::null()
    },
    "format": {
      "sample_rate": Json::number(RATE.to_double()),
      "block_size": Json::number(BLOCK.to_double()),
    },
    "kind": Json::string(kind_name(self.kind)),
    "bpm": Json::number(self.bpm),
    "seconds": Json::number(seconds(self.stats.frames)),
    "stats": self.stats.to_json(),
    "sections": Json::array(
      self.sections.map(s => {
        "part": Json::string(s.part),
        "section": Json::string(s.name),
        "from": Json::number(seconds(s.start)),
        "to": Json::number(seconds(s.end)),
        "stats": s.stats.to_json(),
      }),
    ),
    "layers": Json::array(
      self.layers.map(layer => {
        "name": Json::string(layer.name),
        "stats": layer.stats.to_json(),
        "sections": Json::array(layer.sections.map(s => s.to_json())),
      }),
    ),
  }
}

///|
fn fixed(value : Double, digits : Int32) -> String {
  let scale = @math.pow(10.0, digits.to_double())
  let scaled = (value.abs() * scale).round().to_int64()
  let whole = scaled / scale.to_int64()
  let fraction = (scaled % scale.to_int64() + scale.to_int64()).to_string()
  let sign = if value < 0.0 && scaled != 0L { "-" } else { "" }
  "\{sign}\{whole}.\{fraction[1:]}"
}

///|
fn level_text(level : Double) -> String {
  match dbfs(level) {
    Some(db) => fixed(db, 1)
    None => "-"
  }
}

///|
fn brightness_option_text(brightness : Double?) -> String {
  match brightness {
    Some(hz) => hz.round().to_int().to_string()
    None => "-"
  }
}

///|
fn brightness_text(stats : Stats) -> String {
  brightness_option_text(stats.brightness)
}

///|
/// Spectral brightness of a layer across its active (audible) parts, avoiding
/// dilution from silent parts or tail decay. Falls back to whole-render
/// brightness when there are no parts or no audible part.
fn layer_brightness(layer : Layer) -> Double? {
  if layer.sections.is_empty() {
    return layer.stats.brightness
  }
  let mut weighted = 0.0
  let mut weight_sum = 0.0
  for s in layer.sections {
    if s.rms > SILENCE && s.brightness is Some(hz) {
      let w = s.rms * s.frames.to_double()
      weighted += hz * w
      weight_sum += w
    }
  }
  if weight_sum > 0.0 {
    Some(weighted / weight_sum)
  } else {
    layer.stats.brightness
  }
}

///|
/// Note density of a layer across parts where it actually plays notes, avoiding
/// dilution from silent parts or trailing reverb tail. Falls back to
/// whole-render density when there are no parts.
fn layer_notes_per_second(layer : Layer) -> Double {
  if layer.sections.is_empty() {
    return layer.stats.notes_per_second(RATE)
  }
  let mut active_onsets = 0
  let mut active_frames = 0L
  for s in layer.sections {
    if s.onsets > 0 {
      active_onsets += s.onsets
      active_frames += s.frames.to_int64()
    }
  }
  if active_frames > 0L {
    active_onsets.to_double() * RATE.to_double() / active_frames.to_double()
  } else {
    0.0
  }
}

///|
fn pad(text : String, width : Int32) -> String {
  " ".repeat(@cmp.maximum(0, width - text.length())) + text
}

///|
fn row(cells : Array[String], widths : Array[Int32]) -> String {
  let first = cells[0] +
    " ".repeat(@cmp.maximum(0, widths[0] - cells[0].length()))
  let rest = cells[1:].mapi((i, c) => pad(c, widths[i + 1])).join("  ")
  "\{first}  \{rest}".trim_end().to_owned()
}

///|
pub fn Rendering::to_text(
  self : Rendering,
  path~ : String,
  out~ : String?,
) -> String {
  let target = match out {
    Some(out) => " -> \{out}"
    None => ""
  }
  let names = self.sections.map(s => "\{s.part} \{s.name}")
  let width = names
    .iter()
    .concat(self.layers.iter().map(l => l.name))
    .fold(init=if self.layers.is_empty() { 3 } else { 12 }, (w, n) => {
      @cmp.maximum(w, n.length())
    })
  let lines = [
    "\{path}: \{kind_name(self.kind)}, \{self.bpm} bpm, \{fixed(seconds(self.stats.frames), 2)} s\{target}",
  ]
  let widths = [width, 7, 7, 6, 6, 7, 7, 6, 7]
  lines.push(
    row(
      [
        "", "from", "to", "peak", "RMS", "clipped", "silence", "bright", "notes/s",
      ],
      widths,
    ),
  )
  let stats_row = (name : String, from : Int32, to : Int32, s : Stats) => {
    row(
      [
        name,
        fixed(seconds(from), 2),
        fixed(seconds(to), 2),
        level_text(s.peak),
        level_text(s.rms),
        s.clipped.to_string(),
        fixed(seconds(s.leading_silence), 2),
        brightness_text(s),
        fixed(s.notes_per_second(RATE), 1),
      ],
      widths,
    )
  }
  lines.push(stats_row("all", 0, self.stats.frames, self.stats))
  for i, s in self.sections {
    lines.push(stats_row(names[i], s.start, s.end, s.stats))
  }
  if !self.layers.is_empty() {
    let columns = ["all", ..self.sections.map(s => s.part)]
    let layer_widths = [
      width,
      6,
      7,
      ..columns.map(c => @cmp.maximum(6, c.length())),
    ]
    lines.push("")
    lines.push(
      row(["RMS by layer", "bright", "notes/s", ..columns], layer_widths),
    )
    for layer in self.layers {
      lines.push(
        row(
          [
            layer.name,
            brightness_option_text(layer_brightness(layer)),
            fixed(layer_notes_per_second(layer), 1),
            level_text(layer.stats.rms),
            ..layer.sections.map(s => level_text(s.rms)),
          ],
          layer_widths,
        ),
      )
    }
  }
  lines.join("\n")
}
