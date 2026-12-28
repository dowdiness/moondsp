///|
let note_names : ReadOnlyArray[String] = [
  "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B",
]

///|
/// The notes that start in one stretch of a performance, a JSON object on each
/// line, with their places in that stretch.
priv struct OnsetLog {
  from : Int32
  until : Int32
  rows : StringBuilder
  mut written : Int32
  mut previous : Int32
  /// The notes of the block being rendered, also those that do not fit.
  mut used : Int32
  frames : FixedArray[Int32]
  sounds : FixedArray[@sound.Sound]
  pitches : FixedArray[Double]
  playbacks : FixedArray[@player.OnsetPlayback]
  part_indices : FixedArray[Int32]
  layer_counts : FixedArray[Int32]
  layer_serials : FixedArray[Int64]
  outline : ArrayView[@mini.PartOutline]
  definitions : Map[Int64, String]
}

///|
fn OnsetLog::OnsetLog(
  info : @mini.ScoreInfo,
  from~ : Int32,
  until~ : Int32,
) -> OnsetLog {
  // PatternScheduler drains and clears the previous query's carried notes
  // before querying once more. Each result can dispatch at most once.
  let capacity = 2 * @mini.MAX_EVENTS_PER_QUERY
  let definitions : Map[Int64, String] = Map([])
  for item in info.definitions() {
    let (serial, name) = item
    definitions[serial] = name
  }
  {
    from,
    until,
    rows: StringBuilder(),
    written: 0,
    previous: 0,
    used: 0,
    frames: FixedArray::make(capacity, 0),
    sounds: FixedArray::make(capacity, @sound.default_sound),
    pitches: FixedArray::make(capacity, 0.0 / 0.0),
    playbacks: FixedArray::make(capacity, @player.OnsetPlayback::empty()),
    part_indices: FixedArray::make(capacity, -1),
    layer_counts: FixedArray::make(capacity, 0),
    layer_serials: FixedArray::make(capacity * @player.MAX_BINDING_DEPTH, 0L),
    outline: info.outline(),
    definitions,
  }
}

///|
/// Take a note at a frame of the performance. Allocates nothing.
fn OnsetLog::record(
  self : OnsetLog,
  frame : Int32,
  event : @player.Onset,
) -> Unit {
  guard self.from <= frame && frame < self.until else { return }
  let i = self.used
  self.used += 1
  if i < self.frames.length() {
    self.frames[i] = frame - self.from
    self.sounds[i] = event.sound()
    self.pitches[i] = event.pitch()
    self.playbacks[i] = event.playback()
    self.part_indices[i] = event.part_index()
    let depth = event.definition_count().min(@player.MAX_BINDING_DEPTH)
    self.layer_counts[i] = depth
    let base = i * @player.MAX_BINDING_DEPTH
    for j in 0..<depth {
      self.layer_serials[base + j] = event.definition_serial(j)
    }
  }
}

///|
/// Write the block's notes, in the order they were played.
fn OnsetLog::end_block(self : OnsetLog) -> Unit raise RenderFailure {
  guard self.used <= self.frames.length() else {
    raise TooManyOnsets(self.frames.length())
  }
  for i in 0..<self.used {
    let seq = self.written
    let frame = self.frames[i]
    guard frame >= self.previous else { raise InvalidOnset(seq) }
    let part = part_json(seq, self.outline, self.part_indices[i])
    let base = i * @player.MAX_BINDING_DEPTH
    let serials = self.layer_serials[base:base + self.layer_counts[i]]
    let layers = resolve_layers(seq, self.definitions, serials)
    let note = @sound.Note::{ sound: self.sounds[i], pitch: self.pitches[i], }
    self.rows <+
      "\{onset_line(seq, frame, note, part, layers, self.playbacks[i])}\n"
    self.previous = frame
    self.written += 1
  }
  self.used = 0
}

///|
/// The part of the song that a note belongs to. A pattern has none.
fn part_json(
  seq : Int32,
  outline : ArrayView[@mini.PartOutline],
  part_index : Int32,
) -> Json raise RenderFailure {
  guard part_index != -1 else { return Json::null() }
  guard outline.get(part_index) is Some({ id, name, section, .. }) else {
    raise InvalidOnset(seq)
  }
  { "id": id.value(), "name": name, "section": section }
}

///|
fn resolve_layers(
  seq : Int32,
  definitions : Map[Int64, String],
  serials : ArrayView[Int64],
) -> Array[String] raise RenderFailure {
  let layers : Array[String] = []
  for serial in serials {
    guard definitions.get(serial) is Some(name) else { raise InvalidOnset(seq) }
    layers.push(name)
  }
  layers
}

///|
fn onset_line(
  seq : Int32,
  frame : Int32,
  dispatched : @sound.Note,
  part : Json,
  layers : Array[String],
  playback : @player.OnsetPlayback,
) -> String raise RenderFailure {
  let { sound, pitch, } = dispatched
  let kind = match sound.kind {
    Instrument => "note"
    Sample => "play"
  }
  let duration = playback.duration_samples
  guard duration >= 0L else { raise InvalidOnset(seq) }
  let slice : Json = match playback.slice() {
    Some(s) =>
      {
        "start": control_value_json(seq, s.start),
        "end": control_value_json(seq, s.end),
        "rate": control_value_json(seq, s.rate),
      }
    None => Json::null()
  }
  let row : Json = {
    "seq": seq,
    "sample": frame,
    "seconds": frame.to_double() / RATE.to_double(),
    "kind": kind,
    "sound": sound.name(),
    "pitch": onset_pitch(seq, pitch),
    "note": midi_note_name(pitch),
    "part": part,
    "layers": layers,
    "playback": {
      "duration_samples": Json::number(duration.to_double()),
      "duration_seconds": duration.to_double() / RATE.to_double(),
      "gain": control_value_json(seq, playback.gain),
      "pan": control_value_json(seq, playback.pan),
      "slice": slice,
    },
  }
  row.stringify()
}

///|
fn onset_pitch(seq : Int32, pitch : Double) -> Json raise RenderFailure {
  guard !pitch.is_nan() && !pitch.is_inf() else { raise InvalidOnset(seq) }
  Json::number(pitch)
}

///|
fn midi_note_name(pitch : Double) -> Json {
  if pitch.is_nan() ||
    pitch.is_inf() ||
    pitch != pitch.floor() ||
    pitch < -120.0 ||
    pitch > 240.0 {
    return Json::null()
  }
  let midi = pitch.to_int()
  let pc = (midi % 12 + 12) % 12
  let octave = (midi - pc) / 12 - 1
  Json::string("\{note_names[pc]}\{octave}")
}

///|
fn control_value_json(
  seq : Int32,
  value : @moondsp.ControlValue,
) -> Json raise RenderFailure {
  match value.get() {
    None => Json::null()
    Some(raw) => {
      guard !raw.is_inf() else { raise InvalidOnset(seq) }
      Json::number(raw)
    }
  }
}
