///|
/// Reused after each process(). `used` counts this block only, including
/// overflow. The main report owns the only running total.
priv struct OnsetBlock {
  mut used : Int32
  mut previous : Int32
  frames : FixedArray[Int32]
  sounds : FixedArray[@sound.Sound]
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
  }
}

///|
fn OnsetBlock::record(
  self : OnsetBlock,
  frame : Int32,
  sound : @sound.Sound,
) -> Unit {
  let i = self.used
  self.used += 1
  if i < self.frames.length() {
    self.frames[i] = frame
    self.sounds[i] = sound
  }
}

///|
async fn OnsetBlock::drain(
  self : OnsetBlock,
  total : Int32,
  emit : async (String) -> Unit,
) -> Unit {
  guard self.used <= self.frames.length() else {
    raise TooManyOnsets(self.frames.length())
  }
  let first = total - self.used
  for i in 0..<self.used {
    let seq = first + i
    let frame = self.frames[i]
    guard frame >= self.previous else { raise InvalidOnset(seq) }
    emit(onset_line(seq, frame, self.sounds[i]))
    self.previous = frame
  }
  self.used = 0
}

///|
fn onset_line(
  seq : Int32,
  frame : Int32,
  dispatched : @sound.Sound,
) -> String raise RenderFailure {
  let (kind, sound, pitch) = match dispatched {
    Hit(drum) => ("hit", drum.name(), Json::null())
    Note(instrument, pitch~) =>
      ("note", instrument.name(), onset_pitch(seq, pitch))
    Play(sample, pitch~) => ("play", sample.name(), onset_pitch(seq, pitch))
  }
  let row : Json = {
    "schema": 1,
    "type": "onset",
    "seq": Json::number(seq.to_double()),
    "sample": Json::number(frame.to_double()),
    "sample_rate": Json::number(RATE.to_double()),
    "kind": Json::string(kind),
    "sound": Json::string(sound),
    "pitch": pitch,
  }
  row.stringify()
}

///|
fn onset_pitch(seq : Int32, pitch : Double) -> Json raise RenderFailure {
  guard !pitch.is_nan() && !pitch.is_inf() else { raise InvalidOnset(seq) }
  Json::number(pitch)
}
