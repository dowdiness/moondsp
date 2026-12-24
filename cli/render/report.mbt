///|
fn measure_window(
  window : @plan.FrameWindow,
  samples : ArrayView[Float],
  onsets : Int32,
) -> Stats {
  Stats::analyze(samples[window.start * 2:window.end * 2], onsets~)
}

///|
fn rendering_from(
  spec : @plan.RenderSpec,
  kind : @player.ScoreKind,
  samples : ArrayView[Float],
  onsets : OnsetCounts,
  layers : Array[Layer],
  warnings : Array[@check.Warning],
) -> Rendering {
  let sections = spec.first_pass.mapi((i, run) => {
    part: run.part.name,
    part_id: run.part.id,
    name: run.part.section,
    repetition: run.repetition,
    start: run.window.start,
    end: run.window.end,
    stats: measure_window(run.window, samples, onsets.sections[i]),
  })
  {
    kind,
    bpm: spec.tempo.bpm(),
    samples,
    tail_frames: spec.window.tail_frames(),
    stats: Stats::analyze(samples, onsets=onsets.total),
    sections: sections[:],
    layers: layers[:],
    warnings,
    repeats: spec.repeats,
  }
}

///|
fn layer_sections(
  spec : @plan.RenderSpec,
  solo : @mini.Solo,
  samples : ArrayView[Float],
  onsets : OnsetCounts,
) -> Array[LayerSection] {
  spec.first_pass.mapi((i, run) => {
    referenced: solo.used_in(section=run.part.section),
    stats: measure_window(run.window, samples, onsets.sections[i]),
  })
}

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
fn amplitude_in_db(amplitude : Double) -> Double {
  20.0 * @math.log10(amplitude)
}

///|
fn PeakNormalization::to_json(self : PeakNormalization) -> Json {
  {
    "target_dbfs": Json::number(self.target.dbfs()),
    "gain_db": Json::number(amplitude_in_db(self.gain)),
    "peak_dbfs": Json::number(amplitude_in_db(self.encoded_peak.to_double())),
  }
}

///|
pub fn Rendering::to_json(
  self : Rendering,
  path~ : String,
  wav~ : WavExportReport?,
) -> Json {
  let warnings = self.warnings.map(@check.Warning::to_json)
  self.each_silent_layer((name, span) => {
    let fields : Map[String, Json] = {
      "kind": "silent-layer",
      "layer": Json::string(name),
    }
    if span is Some(run) {
      fields["part"] = Json::string(run.part.name)
      fields["part_id"] = Json::string(run.part.id.value())
      fields["section"] = Json::string(run.part.section)
      fields["repetition"] = Json::number(run.repetition.to_double())
      fields["from"] = Json::number(seconds(run.window.start))
      fields["to"] = Json::number(seconds(run.window.end))
    }
    warnings.push(Json::object(fields))
  })
  let report : Map[String, Json] = {
    "schema": Json::number(SCHEMA.to_double()),
    "command": "render",
    "path": Json::string(path),
    "out": match wav {
      Some(wav_report) => Json::string(wav_report.destination)
      None => Json::null()
    },
    "format": {
      "sample_rate": Json::number(RATE.to_double()),
      "block_size": Json::number(BLOCK.to_double()),
    },
    "kind": Json::string(kind_name(self.kind)),
    "bpm": Json::number(self.bpm),
    "seconds": Json::number(seconds(self.stats.frames)),
    "frames": Json::number(self.stats.frames.to_double()),
    "tail_frames": Json::number(self.tail_frames.to_double()),
    "stats": self.stats.to_json(),
    "sections": Json::array(
      self.sections.map(s => {
        "part": Json::string(s.part),
        "part_id": Json::string(s.part_id.value()),
        "section": Json::string(s.name),
        "repetition": Json::number(s.repetition.to_double()),
        "from": Json::number(seconds(s.start)),
        "to": Json::number(seconds(s.end)),
        "stats": s.stats.to_json(),
      }),
    ),
    "layers": Json::array(
      self.layers.map(layer => {
        "name": Json::string(layer.name()),
        "stats": layer.stats.to_json(),
        "sections": Json::array(layer.sections.map(s => s.stats.to_json())),
      }),
    ),
    "warnings": Json::array(warnings),
  }
  if wav is Some(wav_report) && wav_report.normalization is Some(normalization) {
    report["normalization"] = normalization.to_json()
  }
  Json::object(report)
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
fn PeakNormalization::to_text(self : PeakNormalization) -> String {
  let peak_dbfs = amplitude_in_db(self.encoded_peak.to_double())
  let gain_db = amplitude_in_db(self.gain)
  "WAV peak normalization: \{fixed(peak_dbfs, 2)} dBFS (target \{fixed(self.target.dbfs(), 2)} dBFS, gain \{fixed(gain_db, 2)} dB); stats are pre-normalization"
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
  for section in layer.sections {
    let s = section.stats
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
  for section in layer.sections {
    let s = section.stats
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
fn Section::part_label(self : Section) -> String {
  let id = self.part_id.value()
  let key = "\{id}#\{self.repetition}"
  if self.part == id {
    key
  } else {
    "\{self.part} [\{key}]"
  }
}

///|
/// The report's lines, raw as in `@check.Report::to_lines`.
pub fn Rendering::to_lines(
  self : Rendering,
  path~ : String,
  wav~ : WavExportReport?,
) -> Array[String] {
  let destination_suffix = match wav {
    Some(wav_report) => " -> \{wav_report.destination}"
    None => ""
  }
  let parts = self.sections.map(Section::part_label)
  let width = self.sections
    .iter()
    .mapi((i, s) => parts[i].length() + 1 + s.name.length())
    .concat(self.layers.iter().map(l => l.name().length()))
    .fold(init=if self.layers.is_empty() { 3 } else { 12 }, @cmp.maximum)
  let lines = [
    "\{path}: \{kind_name(self.kind)}, \{self.bpm} bpm, \{fixed(seconds(self.stats.frames), 2)} s\{destination_suffix}",
  ]
  if wav is Some(wav_report) && wav_report.normalization is Some(normalization) {
    lines.push(normalization.to_text())
  }
  if self.repeats && !self.sections.is_empty() {
    lines.push("Part rows: first repetition only")
  }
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
    lines.push(stats_row("\{parts[i]} \{s.name}", s.start, s.end, s.stats))
  }
  if !self.layers.is_empty() {
    let columns = ["all", ..parts]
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
            layer.name(),
            brightness_option_text(layer_brightness(layer)),
            fixed(layer_notes_per_second(layer), 1),
            level_text(layer.stats.rms),
            ..layer.sections.map(s => level_text(s.stats.rms)),
          ],
          layer_widths,
        ),
      )
    }
  }
  for warning in self.warnings {
    lines.push(warning.to_text(path~))
  }
  self.each_silent_layer((name, span) => {
    let message = "warning: layer '\{name}' is silent"
    if span is Some(run) {
      let id = run.part.id.value()
      let identity = if id == run.part.name { "" } else { ", id '\{id}'" }
      let at = fixed(seconds(run.window.start), 3)
      lines.push(
        "\{message} in part '\{run.part.name}' (section '\{run.part.section}'\{identity}, repeat \{run.repetition}, \{at} s)",
      )
    } else {
      lines.push(message)
    }
  })
  lines
}
