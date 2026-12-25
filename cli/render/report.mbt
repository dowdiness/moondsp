///|
fn seconds_text(frames : Int32) -> String {
  "\{fixed(frames.to_double() / RATE.to_double(), 1)} s"
}

///|
/// Whether `seconds_text` shows more than 0.0 s.
fn is_noticeable(frames : Int32) -> Bool {
  frames * 20 >= RATE
}

///|
fn amplitude_in_db(amplitude : Double) -> Double {
  20.0 * @math.log10(amplitude)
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
/// One of the level's amplitudes, unless there is nothing to hear.
fn Level::text(self : Level, amplitude : Double) -> String {
  if self.is_audible() {
    fixed(amplitude_in_db(amplitude), 1)
  } else {
    "silent"
  }
}

///|
fn brightness_text(brightness : Double?) -> String {
  match brightness {
    Some(hz) => "\{hz.round().to_int()} Hz"
    None => "-"
  }
}

///|
fn send_text(send : Double?) -> String {
  match send {
    Some(send) if send > 0.0 => fixed(send, 2)
    _ => "-"
  }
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
/// As in `repeats every 4 cycles`.
fn every_text(n : @time.Rational) -> String {
  if n == @time.Rational::from_int(1) {
    "cycle"
  } else {
    cycles_text(n)
  }
}

///|
/// Pad every cell to its column, to the left of it for those in `left`.
fn table(rows : Array[Array[String]], left~ : Array[Int32]) -> Array[String] {
  let widths = Array::makei(rows[0].length(), i => {
    rows.iter().map(row => row[i].length()).fold(init=0, @cmp.maximum)
  })
  rows.map(row => {
    row
    .mapi((i, cell) => {
      if left.contains(i) {
        cell.pad_end(widths[i], ' ')
      } else {
        cell.pad_start(widths[i], ' ')
      }
    })
    .join("  ")
    .trim_end()
    .to_owned()
  })
}

///|
/// Its name, with the ID when that is another.
fn part_text(name : String, id : @identity.OccurrenceId) -> String {
  if name == id.value() {
    name
  } else {
    "\{name} [\{id.value()}]"
  }
}

///|
fn Section::part_text(self : Section) -> String {
  part_text(self.part, self.part_id)
}

///|
/// What was played, why that much, and how long it lasts.
fn Rendering::length_text(self : Rendering) -> String {
  let score = @check.score_text(self.kind, self.bpm)
  let first = "so only its first \{cycles_text(self.extent.cycles())} are played"
  let played = match self.extent {
    Requested(n) => "\{score}, cut after exactly \{cycles_text(n)}"
    WholeSong(n) => "A song of \{cycles_text(n)} at \{self.bpm} bpm"
    OnePass(lead_in~, pass~) if lead_in.is_zero() =>
      "\{score} that repeats every \{every_text(pass)}, played once"
    OnePass(lead_in~, pass~) =>
      "\{score} that repeats every \{every_text(pass)}, played once after \{cycles_text(lead_in)} of one-shot changes"
    NoRepeat => "\{score} with no repeat found, \{first}"
    LongPass(settles~, pass~) if settles.is_zero() =>
      "\{score} that repeats every \{every_text(pass)}, \{first}"
    LongPass(settles~, pass~) =>
      "\{score} that repeats every \{every_text(pass)} after \{cycles_text(settles)} of one-shot changes, \{first}"
  }
  let ringing = if !is_noticeable(self.tail_frames) {
    ""
  } else if self.cut_ringing {
    ", including \{seconds_text(self.tail_frames)} of ringing that was still not over"
  } else {
    ", including \{seconds_text(self.tail_frames)} of ringing"
  }
  "\{played}. It lasts \{seconds_text(self.whole.frames)}\{ringing}."
}

///|
/// Each layer that plays without a sound, with the parts where it does.
fn Rendering::silence_lines(self : Rendering) -> Array[String] {
  [
    for layer in self.layers if !layer.silent.is_empty() => {
      let place = match layer.at {
        Some(at) => {
          let { line, column, .. } = @check.position(self.text, at)
          " at \{line}:\{column}"
        }
        None => ""
      }
      let parts = [
        for run in layer.silent if run is Some(run) => {
          let part = part_text(run.part.name, run.part.id)
          if run.repetition == 1L {
            part
          } else {
            "\{part} (repeat \{run.repetition})"
          }
        }
      ]
      let parts = match parts {
        [] => ""
        [only] => " in part \{only}"
        parts => " in parts \{parts.join(", ")}"
      }
      "Warning\{place}: \{excerpt(layer.name)} makes no sound\{parts}"
    }
  ]
}

///|
/// The peak, the clipping and the silence before the first sound.
fn Rendering::sound_lines(self : Rendering) -> Array[String] {
  let { peak, clipped, .. } = self.whole
  guard dbfs(peak) is Some(db) else { return ["There is no sound."] }
  let clipping = if clipped == 0 {
    "never clips"
  } else {
    let parts = [
      for section in self.sections if section.stats.clipped > 0 => {
        section.part_text()
      }
    ]
    let parts = if parts.is_empty() {
      ""
    } else {
      ", during \{parts.join(", ")}"
    }
    "clips in \{clipped} samples\{parts}"
  }
  let lines = ["The sound peaks at \{fixed(db, 1)} dB and \{clipping}."]
  let late = [
    for section in self.sections if section.stats.starts_late() => {
      "\{section.part_text()} (\{seconds_text(section.stats.level.leading_silence)})"
    }
  ]
  if !late.is_empty() {
    lines.push("Parts that start with silence: \{late.join(", ")}.")
  } else if self.stats.starts_late() {
    lines.push(
      "It starts after \{seconds_text(self.stats.level.leading_silence)} of silence.",
    )
  }
  lines
}

///|
fn Stats::starts_late(self : Stats) -> Bool {
  self.level.is_audible() && is_noticeable(self.level.leading_silence)
}

///|
fn PeakNormalization::to_text(self : PeakNormalization) -> String {
  let peak = amplitude_in_db(self.encoded_peak.to_double())
  let gain = amplitude_in_db(self.gain)
  "The WAV is changed by \{fixed(gain, 2)} dB to peak at \{fixed(peak, 2)} dB. Every level here is from before that."
}

///|
fn Stats::row(
  self : Stats,
  name : String,
  cycles : @time.Span,
) -> Array[String] {
  [
    name,
    "\{cycles.start}..\{cycles.end}",
    self.level.text(self.level.rms),
    self.level.text(self.level.peak),
    brightness_text(self.brightness),
    fixed(self.level.notes_per_second(RATE), 1),
  ]
}

///|
fn Rendering::part_table(self : Rendering) -> Array[String] {
  let whole = match (self.extent, self.kind) {
    (WholeSong(_) | OnePass(..), Song) => "whole song"
    (WholeSong(_) | OnePass(..), Pattern) => "whole pattern"
    _ => "all played"
  }
  let widest = self.sections
    .iter()
    .map(s => s.part_text().length())
    .fold(init=0, @cmp.maximum)
  table(
    left=[0],
    [
      ["Part", "Cycles", "Level", "Peak", "Brightness", "Notes/s"],
      self.stats.row(
        whole,
        @time.Span(@time.Rational::from_int(0), self.extent.cycles()),
      ),
      ..self.sections.map(s => {
        s.stats.row(
          "\{s.part_text().pad_end(widest, ' ')}  \{s.name}",
          s.cycles,
        )
      }),
    ],
  )
}

///|
const EXCERPT : Int32 = 28

///|
/// The start of a layer's name or code, on one line.
fn excerpt(code : String) -> String {
  let text = code
    .split(" ")
    .flat_map(word => word.split("\n"))
    .flat_map(word => word.split("\t"))
    .map(word => word.trim())
    .filter(word => !word.is_empty())
    .collect()
    .join(" ")
  let chars = text.to_array()
  if chars.length() <= EXCERPT {
    text
  } else {
    "\{String::from_array(chars[:EXCERPT - 1]).trim_end()}…"
  }
}

///|
/// The parts that use the layer, each with its level unless all are the same.
fn Rendering::parts_text(self : Rendering, layer : Layer) -> String {
  let played = [
    for i, level in layer.sections if level is Some(level) => {
      (self.sections[i].part_text(), level.text(level.rms))
    }
  ]
  if played.iter().all(p => p.1 == played[0].1) {
    if played.length() == self.sections.length() && played.length() > 1 {
      "every part"
    } else {
      played.map(p => p.0).join(", ")
    }
  } else {
    played.map(p => "\{p.0} (\{p.1})").join(", ")
  }
}

///|
fn Rendering::layer_table(self : Rendering) -> Array[String] {
  let rows = [
    ["Line", "Layer", "Level", "Brightness", "Notes/s", "Room", "Delay"],
    ..self.layers.map(layer => {
      let (level, density) = match layer.played {
        Some(l) => (l.text(l.rms), fixed(l.notes_per_second(RATE), 1))
        None => ("not played", "-")
      }
      [
        layer.at
        .map(at => "\{@check.position(self.text, at).line}")
        .unwrap_or("-"),
        excerpt(layer.name),
        level,
        brightness_text(layer.brightness),
        density,
        send_text(layer.room),
        send_text(layer.delay),
      ]
    }),
  ]
  if self.sections.is_empty() {
    table(rows, left=[1])
  } else {
    for i, row in rows {
      row.push(
        if i == 0 {
          "Plays in"
        } else {
          self.parts_text(self.layers[i - 1])
        },
      )
    }
    table(rows, left=[1, 7])
  }
}

///|
/// The report's lines, raw as in `@check.Report::to_lines`. The same score and
/// length give the same lines, whatever the files are called.
pub fn Rendering::to_lines(
  self : Rendering,
  wav? : EncodedWav,
) -> Array[String] {
  let lines = [
    self.length_text(),
    ..self.warnings.map(@check.Warning::to_text),
    ..self.silence_lines(),
    "",
    ..@check.budget_lines(self.budgets, sample_rate=RATE, block_size=BLOCK),
    "",
    ..self.sound_lines(),
  ]
  if wav is Some({ normalization: Some(normalization), .. }) {
    lines.push(normalization.to_text())
  }
  lines.push("")
  lines.append(self.part_table())
  if self.repeats && !self.sections.is_empty() {
    lines.push("Each part is measured the first time it plays.")
  }
  lines.push("")
  if !self.layers.is_empty() {
    lines.append(self.layer_table())
    lines.push("")
  }
  lines.push("Levels are average (RMS) dB, where 0 is full scale.")
  if !self.layers.is_empty() {
    let place = if self.sections.is_empty() {
      ""
    } else {
      " only while their parts play,"
    }
    lines.push("Layers are measured\{place} before room, delay and master.")
    lines.push("A layer includes any lets it uses, so layers can overlap.")
    if self.layers.iter().any(layer => layer.at is None) {
      lines.push("(rest) is what sounds outside every let.")
    }
  }
  lines
}
