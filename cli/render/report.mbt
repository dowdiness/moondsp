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
/// Its name, with the ID when that is another.
fn part_text(name : String, id : @identity.OccurrenceId) -> String {
  if name == id.0 {
    name
  } else {
    "\{name} [\{id.0}]"
  }
}

///|
/// Some parts by name. A score can have a hundred.
fn some_of(parts : Array[String]) -> String {
  if parts.length() <= 8 {
    parts.join(", ")
  } else {
    "\{parts[:6].join(", ")} and \{parts.length() - 6} more"
  }
}

///|
fn Section::part_text(self : Section) -> String {
  part_text(self.part, self.part_id)
}

///|
/// The score and how it repeats, as in `A pattern at 120 bpm that repeats every
/// 2 cycles`.
fn Job::score_text(self : Job) -> String {
  let { extent, tempo, .. } = self.spec
  let score = match self.accepted.cue.score().kind() {
    Pattern => "A pattern"
    Song => "A song"
  }
  let bpm = "at \{tempo.bpm()} bpm"
  let repeats = (pass, settles : @time.Rational) => {
    let changes = if settles.is_zero() {
      ""
    } else {
      " after \{cycles_text(settles)} of one-shot changes"
    }
    "\{score} \{bpm} that repeats every \{every_text(pass)}\{changes}"
  }
  match extent {
    WholeSong(n) => "\{score} of \{cycles_text(n)} \{bpm}"
    OnePass(lead_in=settles, pass~) | LongPass(settles~, pass~) =>
      repeats(pass, settles)
    NoRepeat => "\{score} \{bpm} with no repeat found"
  }
}

///|
/// What is known before anything is played: the score, what may be wrong with
/// it, and how near it is to the limits of live playback.
pub fn Job::to_lines(self : Job) -> Array[String] {
  [
    "\{self.score_text()}.",
    ..self.accepted.warnings.map(@check.Warning::to_text),
    "",
    ..self.accepted.budget_lines(),
  ]
}

///|
/// How much was played, and how long it lasts.
fn Rendering::length_text(self : Rendering) -> String {
  if self.spec.range is Some(range) {
    return self.range_text(range)
  }
  let { extent, .. } = self.spec
  let played = match extent {
    WholeSong(_) | OnePass(..) => "Played once, it lasts"
    NoRepeat | LongPass(..) =>
      "Only its first \{cycles_text(extent.cycles())} were played, which last"
  }
  let ringing = if !is_noticeable(self.tail_frames) {
    ""
  } else if self.cut_ringing {
    ", including \{seconds_text(self.tail_frames)} of ringing that was still not over"
  } else {
    ", including \{seconds_text(self.tail_frames)} of ringing"
  }
  "\{played} \{seconds_text(self.whole.frames())}\{ringing}."
}

///|
fn Rendering::range_text(self : Rendering, range : @time.Span) -> String {
  let { frames, endless, } = self.lead
  let text = "Cycles \{range.start}..\{range.end} last \{seconds_text(self.whole.frames())}, and sound as they do in the whole score."
  guard frames > 0L else { return text }
  let played = if frames == self.spec.from {
    "All before them was"
  } else {
    "The \{seconds_text(frames.to_int())} before them were"
  }
  let why = match endless {
    [] => "what still sounds in them"
    [name] => "\{name}, which may never come to rest"
    names => "\{names.join(", ")}, which may never come to rest"
  }
  "\{text} \{played} played too, for \{why}."
}

///|
/// Each layer that plays without a sound, with the parts where it does.
fn Rendering::silence_lines(self : Rendering) -> Array[String] {
  [
    for layer in self.layers if !layer.silent.is_empty() => {
      let place = match layer.at {
        Some(at) => {
          let { line, column, .. } = @mini.TextPosition(self.accepted.text, at)
          " at \{line}:\{column}"
        }
        None => ""
      }
      let parts = [
        for run in layer.silent if run is Some(run) => {
          part_text(run.part.name, run.part.id)
        }
      ]
      let parts = match parts {
        [] => ""
        [only] => " in part \{only}"
        parts => " in parts \{some_of(parts)}"
      }
      "Warning\{place}: \{layer.name} makes no sound\{parts}"
    }
  ]
}

///|
fn Rendering::too_loud_lines(self : Rendering) -> Array[String] {
  let { peak, clipped, .. } = self.whole
  guard clipped > 0 else { return [] }
  let parts = [
    for section in self.sections if section.stats.clipped > 0 => {
      section.part_text()
    }
  ]
  let place = if parts.is_empty() { "" } else { " in \{some_of(parts)}" }
  [
    "Warning: the sound goes \{fixed(amplitude_in_db(peak), 1)} dB above full scale\{place}, in \{clipped} samples. Lower the gains.",
  ]
}

///|
/// The peak and the silence before the first sound.
fn Rendering::sound_lines(self : Rendering) -> Array[String] {
  let { peak, clipped, .. } = self.whole
  guard dbfs(peak) is Some(db) else { return ["There is no sound."] }
  let clipping = if clipped == 0 { " and never clips" } else { "" }
  let lines = [
    "The sound peaks at \{fixed(db, 1)} dB\{clipping}.",
    Loudness(self.whole.samples).to_text(),
  ]
  let late = [
    for section in self.sections if section.stats.starts_late() => {
      "\{section.part_text()} (\{seconds_text(section.stats.level.leading_silence)})"
    }
  ]
  if !late.is_empty() {
    lines.push("Parts that start with silence: \{some_of(late)}.")
  } else if self.stats.starts_late() {
    lines.push(
      "It starts after \{seconds_text(self.stats.level.leading_silence)} of silence.",
    )
  }
  lines
}

///|
fn Loudness::to_text(self : Loudness) -> String {
  let peak = match self.true_peak {
    Some(peak) => "\{fixed(peak, 1)} dBTP"
    None => "silent"
  }
  match (self.integrated, self.range) {
    (Some(loudness), Some(range)) =>
      "Its loudness is \{fixed(loudness, 1)} LUFS, with a range of \{fixed(range, 1)} LU and a true peak of \{peak}."
    (Some(loudness), None) =>
      "Its loudness is \{fixed(loudness, 1)} LUFS, with a true peak of \{peak}. It is too short for a range."
    (None, _) =>
      "It is too short or too quiet for a loudness, with a true peak of \{peak}."
  }
}

///|
fn Stats::starts_late(self : Stats) -> Bool {
  self.level.is_audible() && is_noticeable(self.level.leading_silence)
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
/// Whether it is all of the score.
fn Rendering::is_whole(self : Rendering) -> Bool {
  self.spec is { range: None, extent: WholeSong(_) | OnePass(..), .. }
}

///|
/// All that was played.
fn Rendering::whole_name(self : Rendering) -> String {
  if !self.is_whole() {
    return "all played"
  }
  match self.accepted.cue.score().kind() {
    Song => "whole song"
    Pattern => "whole pattern"
  }
}

///|
fn Rendering::part_table(self : Rendering) -> Array[String] {
  let widest = self.sections
    .iter()
    .map(s => s.part_text().length())
    .fold(init=0, @cmp.maximum)
  @check.table(
    left=[0],
    [
      ["Part", "Cycles", "Level", "Peak", "Brightness", "Notes/s"],
      self.stats.row(self.whole_name(), self.spec.cycles()),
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
/// Where the layer is written, from 1.
fn Rendering::line_of(self : Rendering, layer : Layer) -> Int32? {
  layer.at.map(at => @mini.TextPosition(self.accepted.text, at).line)
}

///|
fn Rendering::layer_table(self : Rendering) -> Array[String] {
  let rows = [
    ["Line", "Layer", "Level", "Brightness", "Notes/s", "Room", "Delay"],
    ..self.layers.map(layer => {
      let (level, density) = match layer.level {
        Some(l) => (l.text(l.rms), fixed(l.notes_per_second(RATE), 1))
        None => ("not played", "-")
      }
      [
        self.line_of(layer).map_or("-", line => "\{line}"),
        layer.name,
        level,
        brightness_text(layer.brightness),
        density,
        send_text(layer.room),
        send_text(layer.delay),
      ]
    }),
  ]
  if self.sections.is_empty() {
    @check.table(rows, left=[1])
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
    @check.table(rows, left=[1, 7])
  }
}

///|
/// How the score sounds, which follows `Job::to_lines` in the report. The same
/// score gives the same lines, whatever is written of it.
pub fn Rendering::to_lines(self : Rendering) -> Array[String] {
  let lines = [
    self.length_text(),
    ..self.too_loud_lines(),
    ..self.silence_lines(),
    ..self.sound_lines(),
    "",
    ..self.part_table(),
  ]
  lines.push("")
  if !self.layers.is_empty() {
    lines.append(self.layer_table())
    lines.push("")
  }
  lines.push("Levels are average (RMS) dB, where 0 is full scale.")
  if dbfs(self.whole.peak) is Some(_) {
    lines.push(
      "Loudness is of all that was played, before --normalize, by ITU-R BS.1770 and EBU Tech 3342.",
    )
  }
  if !self.layers.is_empty() {
    let place = if self.sections.is_empty() {
      ""
    } else {
      " only while their parts play,"
    }
    let behind = if self.has_effects {
      "the sounds after a phrase, "
    } else {
      ""
    }
    lines.push(
      "Layers are measured\{place} before \{behind}room, delay and master.",
    )
    lines.push("A layer includes any lets it uses, so layers can overlap.")
    if self.layers.iter().any(layer => layer.at is None) {
      lines.push("(rest) is what sounds outside every let.")
    }
  }
  lines
}
