///|
/// Reused after each process(). `used` counts this block only, including
/// overflow. The main report owns the only running total.
priv struct OnsetBlock {
  mut used : Int32
  mut previous : Int32
  frames : FixedArray[Int32]
  sounds : FixedArray[@sound.Sound]
  playbacks : FixedArray[@player.OnsetPlayback]
}

///|
fn OnsetBlock::OnsetBlock() -> OnsetBlock {
  // PatternScheduler drains and clears the previous query's carried notes
  // before querying once more. Each result can dispatch at most once.
  let capacity = 2 * @mini.MAX_EVENTS_PER_QUERY
  {
    used: 0,
    previous: 0,
    frames: FixedArray::make(capacity, 0),
    sounds: FixedArray::make(capacity, Hit(Kick)),
    playbacks: FixedArray::make(capacity, @player.OnsetPlayback::empty()),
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
    self.sounds[i] = event.sound()
    self.playbacks[i] = event.playback()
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
    emit(onset_line(seq, frame, self.sounds[i], self.playbacks[i]))
    self.previous = frame
  }
  self.used = 0
}

///|
fn onset_line(
  seq : Int32,
  frame : Int32,
  dispatched : @sound.Sound,
  playback : @player.OnsetPlayback,
) -> String raise RenderFailure {
  let (kind, sound, pitch) = match dispatched {
    Hit(drum) => ("hit", drum.name(), Json::null())
    Note(instrument, pitch~) =>
      ("note", instrument.name(), onset_pitch(seq, pitch))
    Play(sample, pitch~) => ("play", sample.name(), onset_pitch(seq, pitch))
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
    "type": "onset",
    "seq": seq,
    "sample": frame,
    "sample_rate": RATE,
    "kind": kind,
    "sound": sound,
    "pitch": pitch,
    "playback": {
      "duration_samples": Json::number(duration.to_double()),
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
