///|
const SCHEMA : Int32 = 2

///|
fn seconds(frames : Int32) -> Double {
  frames.to_double() / RATE.to_double()
}

///|
fn number_or_null(value : Double?) -> Json {
  match value {
    Some(value) => Json::number(value)
    None => Json::null()
  }
}

///|
fn level_json(level : Double) -> Json {
  number_or_null(dbfs(level))
}

///|
fn Level::fields(self : Level) -> Map[String, Json] {
  {
    "peak_dbfs": level_json(self.peak),
    "rms_dbfs": level_json(self.rms),
    "leading_silence": Json::number(seconds(self.leading_silence)),
    "onsets": Json::number(self.onsets.to_double()),
    "notes_per_second": Json::number(self.notes_per_second(RATE)),
  }
}

///|
fn Stats::to_json(self : Stats) -> Json {
  let fields = self.level.fields()
  fields["clipped"] = Json::number(self.clipped.to_double())
  fields["brightness_hz"] = number_or_null(self.brightness)
  Json::object(fields)
}

///|
fn Layer::to_json(self : Layer) -> Json {
  let before_mix = self.level.fields()
  before_mix["brightness_hz"] = number_or_null(self.brightness)
  before_mix["room"] = number_or_null(self.room)
  before_mix["delay"] = number_or_null(self.delay)
  before_mix["sections"] = Json::array(
    self.sections.map(level => Json::object(level.fields())),
  )
  { "name": Json::string(self.name()), "before_mix": Json::object(before_mix) }
}

///|
/// Each `let` that plays without a sound, and the part, or `None` in a pattern.
fn Rendering::each_silent_layer(
  self : Rendering,
  emit : (String, @plan.PartRun?) -> Unit,
) -> Unit {
  for layer in self.layers {
    for run in layer.silent {
      emit(layer.name(), run)
    }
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
    "seconds": Json::number(seconds(self.stats.level.frames)),
    "frames": Json::number(self.stats.level.frames.to_double()),
    "tail_frames": Json::number(self.tail_frames.to_double()),
    "length": extent_json(self.extent),
    "cut_ringing": Json::boolean(self.cut_ringing),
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
    "layers": Json::array(self.layers.map(Layer::to_json)),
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
fn brightness_text(brightness : Double?) -> String {
  match brightness {
    Some(hz) => hz.round().to_int().to_string()
    None => "-"
  }
}

///|
fn send_text(send : Double?) -> String {
  match send {
    Some(send) => fixed(send, 2)
    None => "-"
  }
}

///|
/// A layer's notes per second over the sections where it plays notes, or over
/// the whole render when there are no sections.
fn layer_notes_per_second(layer : Layer) -> Double {
  if layer.sections.is_empty() {
    return layer.level.notes_per_second(RATE)
  }
  let active = layer.sections.iter().filter(section => section.onsets > 0)
  let (onsets, frames) = active.fold(init=(0, 0L), (sum, section) => {
    (sum.0 + section.onsets, sum.1 + section.frames.to_int64())
  })
  if frames > 0L {
    onsets.to_double() * RATE.to_double() / frames.to_double()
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
const LAYER_TABLE : String = "RMS before the mix"

///|
fn Rendering::layer_table(
  self : Rendering,
  parts : ArrayView[String],
  width : Int32,
) -> Array[String] {
  let columns = ["all", ..parts]
  let widths = [
    width,
    6,
    7,
    4,
    5,
    ..columns.map(c => @cmp.maximum(6, c.length())),
  ]
  [
    row([LAYER_TABLE, "bright", "notes/s", "room", "delay", ..columns], widths),
    ..self.layers.map(layer => {
      row(
        [
          layer.name(),
          brightness_text(layer.brightness),
          fixed(layer_notes_per_second(layer), 1),
          send_text(layer.room),
          send_text(layer.delay),
          level_text(layer.level.rms),
          ..layer.sections.map(section => level_text(section.rms)),
        ],
        widths,
      )
    }),
    "Layer levels include gain, pan and ducking, but not room, delay or master.",
  ]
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
    .fold(
      init=if self.layers.is_empty() { 3 } else { LAYER_TABLE.length() },
      @cmp.maximum,
    )
  let lines = [
    "\{path}: \{kind_name(self.kind)}, \{self.bpm} bpm, \{fixed(seconds(self.stats.level.frames), 2)} s\{destination_suffix}",
  ]
  lines.push(self.length_text())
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
        level_text(s.level.peak),
        level_text(s.level.rms),
        s.clipped.to_string(),
        fixed(seconds(s.level.leading_silence), 2),
        brightness_text(s.brightness),
        fixed(s.level.notes_per_second(RATE), 1),
      ],
      widths,
    )
  }
  lines.push(stats_row("all", 0, self.stats.level.frames, self.stats))
  for i, s in self.sections {
    lines.push(stats_row("\{parts[i]} \{s.name}", s.start, s.end, s.stats))
  }
  if !self.layers.is_empty() {
    lines.push("")
    lines.push_iter(self.layer_table(parts, width).iter())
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

///|
/// How much of the score was played, and why.
fn extent_json(extent : @plan.Extent) -> Json {
  let fields : Map[String, Json] = {
    "cycles": Json::number(extent.cycles().to_double()),
  }
  let choice = match extent {
    Requested(_) => "requested"
    WholeSong(_) => "whole-song"
    OnePass(lead_in~, pass~) => {
      fields["lead_in"] = Json::number(lead_in.to_double())
      fields["pass"] = Json::number(pass.to_double())
      "one-pass"
    }
    NoRepeat => "no-repeat"
    LongPass(settles~, pass~) => {
      fields["settles"] = Json::number(settles.to_double())
      fields["pass"] = Json::number(pass.to_double())
      "long-pass"
    }
  }
  fields["choice"] = Json::string(choice)
  Json::object(fields)
}

///|
fn cycles_text(n : @time.Rational) -> String {
  if n == @time.Rational::from_int(1) {
    "1 cycle"
  } else {
    "\{n} cycles"
  }
}

///|
fn Rendering::length_text(self : Rendering) -> String {
  let first = "the first \{cycles_text(self.extent.cycles())}"
  let body = match self.extent {
    Requested(n) => return "exactly \{cycles_text(n)}"
    WholeSong(n) => "the whole song, \{cycles_text(n)}"
    OnePass(lead_in~, pass~) if lead_in.is_zero() =>
      "one pass of the loop, \{cycles_text(pass)}"
    OnePass(lead_in~, pass~) =>
      "\{cycles_text(lead_in)} of one-shot changes, then one pass of the loop, \{cycles_text(pass)}"
    NoRepeat => "\{first}: no repeat was found"
    LongPass(settles~, pass~) if settles.is_zero() =>
      "\{first}: one full pass takes \{cycles_text(pass)}"
    LongPass(settles~, pass~) =>
      "\{first}: one-shot changes take \{cycles_text(settles)}, and one full pass \{cycles_text(pass)}"
  }
  let ring = "rings \{fixed(seconds(self.tail_frames), 1)} s"
  if self.cut_ringing {
    "\{body}; \{ring}, not over after \{@plan.LONGEST_RING} s"
  } else {
    "\{body}; \{ring}"
  }
}
