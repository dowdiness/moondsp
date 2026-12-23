///|
let note_names : ReadOnlyArray[String] = [
  "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B",
]

///|
/// Resolved song-part placement for a single onset, or `Pattern` when outside a song.
priv enum OnsetPart {
  Pattern
  SongPart(@mini.PartOutline, repetition~ : Int64)
}

///|
impl ToJson for OnsetPart with fn to_json(self) {
  match self {
    Pattern => Json::null()
    SongPart(outline, repetition~) =>
      {
        "id": outline.id.value(),
        "name": outline.name,
        "section": outline.section,
        "repetition": Json::number(repetition.to_double()),
      }
  }
}

///|
/// Reused after each process(). `used` counts this block only, including
/// overflow. The main report owns the only running total.
priv struct OnsetBlock {
  mut used : Int32
  mut previous : Int32
  frames : FixedArray[Int32]
  drums : FixedArray[@sound.Drum]
  instruments : FixedArray[@sound.Instrument]
  samples : FixedArray[@sound.Sample?]
  pitches : FixedArray[Double]
  playbacks : FixedArray[@player.OnsetPlayback]
  part_indices : FixedArray[Int32]
  repetitions : FixedArray[Int64]
  layer_counts : FixedArray[Int32]
  layer_serials : FixedArray[Int64]
  outline : ArrayView[@mini.PartOutline]
  definitions : Map[Int64, String]
}

///|
fn OnsetBlock::OnsetBlock(info : @mini.ScoreInfo) -> OnsetBlock {
  // PatternScheduler drains and clears the previous query's carried notes
  // before querying once more. Each result can dispatch at most once.
  let capacity = 2 * @mini.MAX_EVENTS_PER_QUERY
  let definitions : Map[Int64, String] = Map([])
  for item in info.definitions() {
    let (serial, name) = item
    definitions[serial] = name
  }
  {
    used: 0,
    previous: 0,
    frames: FixedArray::make(capacity, 0),
    drums: FixedArray::make(capacity, Kick),
    instruments: FixedArray::make(capacity, @sound.Instrument::default()),
    samples: FixedArray::make(capacity, None),
    pitches: FixedArray::make(capacity, 0.0 / 0.0),
    playbacks: FixedArray::make(capacity, @player.OnsetPlayback::empty()),
    part_indices: FixedArray::make(capacity, -1),
    repetitions: FixedArray::make(capacity, 0L),
    layer_counts: FixedArray::make(capacity, 0),
    layer_serials: FixedArray::make(capacity * @player.MAX_BINDING_DEPTH, 0L),
    outline: info.outline(),
    definitions,
  }
}

///|
/// Records one onset without allocating.
fn OnsetBlock::record(
  self : OnsetBlock,
  frame : Int32,
  event : @player.Onset,
) -> Unit {
  let i = self.used
  self.used += 1
  if i < self.frames.length() {
    self.frames[i] = frame
    self.drums[i] = event.drum()
    self.instruments[i] = event.instrument()
    self.samples[i] = event.sample()
    self.pitches[i] = event.pitch()
    self.playbacks[i] = event.playback()
    self.part_indices[i] = event.part_index()
    self.repetitions[i] = event.repetition()
    let depth = event.definition_count().min(@player.MAX_BINDING_DEPTH)
    self.layer_counts[i] = depth
    let base = i * @player.MAX_BINDING_DEPTH
    for j in 0..<depth {
      self.layer_serials[base + j] = event.definition_serial(j)
    }
  }
}

///|
/// Emits every recorded onset in dispatch order after checking capacity
/// and monotonicity against earlier blocks.
async fn OnsetBlock::drain(
  self : OnsetBlock,
  total : Int32,
  emit : async (String) -> Unit,
) -> Unit {
  let count = self.used
  guard count <= self.frames.length() else {
    raise TooManyOnsets(self.frames.length())
  }
  let first = total - count
  for i in 0..<count {
    let seq = first + i
    let frame = self.frames[i]
    guard frame >= self.previous else { raise InvalidOnset(seq) }
    let part = resolve_part(
      seq,
      self.outline,
      self.part_indices[i],
      self.repetitions[i],
    )
    let base = i * @player.MAX_BINDING_DEPTH
    let serials = self.layer_serials[base:base + self.layer_counts[i]]
    let layers = resolve_layers(seq, self.definitions, serials)
    let sound = resolve_sound(
      self.drums[i],
      self.instruments[i],
      self.samples[i],
      self.pitches[i],
    )
    emit(onset_line(seq, frame, sound, part, layers, self.playbacks[i]))
    self.previous = frame
  }
  self.used = 0
}

///|
fn resolve_sound(
  drum : @sound.Drum,
  instrument : @sound.Instrument,
  sample : @sound.Sample?,
  pitch : Double,
) -> @sound.Sound {
  if pitch.is_nan() {
    Hit(drum)
  } else if sample is Some(s) {
    Play(s, pitch~)
  } else {
    Note(instrument, pitch~)
  }
}

///|
fn resolve_part(
  seq : Int32,
  outline : ArrayView[@mini.PartOutline],
  part_index : Int32,
  repetition : Int64,
) -> OnsetPart raise RenderFailure {
  if part_index == -1 {
    guard repetition == 0L else { raise InvalidOnset(seq) }
    Pattern
  } else {
    guard part_index >= 0 && part_index < outline.length() && repetition > 0L else {
      raise InvalidOnset(seq)
    }
    SongPart(outline[part_index], repetition~)
  }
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
  dispatched : @sound.Sound,
  part : OnsetPart,
  layers : Array[String],
  playback : @player.OnsetPlayback,
) -> String raise RenderFailure {
  let (kind, sound, pitch, note) = match dispatched {
    Hit(drum) => ("hit", drum.name(), Json::null(), Json::null())
    Note(instrument, pitch~) =>
      (
        "note",
        instrument.name(),
        onset_pitch(seq, pitch),
        midi_note_name(pitch),
      )
    Play(sample, pitch~) =>
      ("play", sample.name(), onset_pitch(seq, pitch), midi_note_name(pitch))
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
    "sound": sound,
    "pitch": pitch,
    "note": note,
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
