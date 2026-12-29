///|
/// The windows in which a recording is loud or not last 10 ms.
const LOUD_WINDOW : Int32 = RATE / 100

///|
/// How far below its loudest window a recording still counts as loud, as a ratio
/// of powers: 20 dB.
const LOUD_RANGE : Double = 100.0

///|
/// The samples of one sample, at the rate of the render.
priv struct PCM {
  values : FixedArray[Float]
  layout : @moondsp.PcmLayout
}

///|
async fn PCM::read(
  sample : @sound.Sample,
  read_sample : async (String) -> (Bytes, @sample_assets.ChannelPolicy)?,
) -> PCM {
  match sample.waveform {
    Generated(generator) =>
      { values: @sounds.generate(generator, offline_rate()), layout: Mono, }
    Recorded => PCM::decode(sample, read_sample(sample.sound.name()))
  }
}

///|
fn PCM::decode(
  sample : @sound.Sample,
  file : (Bytes, @sample_assets.ChannelPolicy)?,
) -> PCM raise RenderFailure {
  guard file is Some((bytes, channels)) else { raise MissingSample(sample) }
  let (values, layout) = @sample_assets.prepare_pcm(
    bytes,
    offline_rate(),
    channels~,
    max_frames=FrameCount(@sample_bank.MAX_FRAMES),
  ) catch {
    InvalidFlac(error) => raise UndecodableSample(sample, error)
    InvalidRecording(reason) => raise InvalidRecording(sample, reason)
    TooManyFrames(_) => raise UnusableSample(sample, Limit(sample, Length))
  }
  { values, layout, }
}

///|
fn PCM::register(
  self : PCM,
  store : @moondsp.SampleStore,
  sample : @sound.Sample,
) -> Unit raise RenderFailure {
  @sounds.register_pcm(store, sample, self.values, layout=self.layout) catch {
    error => raise UnusableSample(sample, error)
  }
}

///|
/// How long a sample is, how loud, and where: from the first to the last of its
/// windows that are within 20 dB of the loudest.
#derive(Eq, @debug.Debug)
pub struct Profile {
  frames : Int32
  peak : Double
  loud_from : Int32
  loud_until : Int32
}

///|
fn PCM::measure(self : PCM) -> Profile {
  let width = self.layout.width()
  let frames = self.values.length() / width
  let mut peak = 0.0
  let powers = Array::makei((frames + LOUD_WINDOW - 1) / LOUD_WINDOW, window => {
    let start = window * LOUD_WINDOW * width
    let end = (start + LOUD_WINDOW * width).min(self.values.length())
    let mut squares = 0.0
    for value in self.values[start:end] {
      let value = value.to_double()
      peak = peak.max(value.abs())
      squares += value * value
    }
    squares / (end - start).to_double()
  })
  let least = powers.iter().fold(init=0.0, (a, b) => a.max(b)) / LOUD_RANGE
  let is_loud = power => power >= least
  guard! powers.search_by(is_loud) is Some(first)
  guard! powers.rev().search_by(is_loud) is Some(after)
  {
    frames,
    peak,
    loud_from: first * LOUD_WINDOW,
    loud_until: ((powers.length() - after) * LOUD_WINDOW).min(frames),
  }
}

///|
/// As long as people say it: two digits, or whole seconds.
fn short_seconds(frames : Int32) -> String {
  let seconds = frames.to_double() / RATE.to_double()
  let text = if seconds >= 9.95 {
    "\{seconds.round().to_int()}"
  } else if seconds >= 0.995 {
    fixed(seconds, 1)
  } else if seconds >= 0.0995 {
    fixed(seconds, 2)
  } else {
    fixed(seconds, 3)
  }
  "\{text} s"
}

///|
fn hundredths_text(n : Int64) -> String {
  "\{n.to_double() / 100.0}"
}

///|
/// Its ends are rounded outwards, so that they hold all that is loud.
fn Profile::to_text(self : Profile) -> String {
  let { frames, peak, loud_from, loud_until, } = self
  let length = short_seconds(frames)
  guard dbfs(peak) is Some(db) else { return "\{length}, silent" }
  let whole = frames.to_int64()
  let from = loud_from.to_int64() * 100L / whole
  let until = (loud_until.to_int64() * 100L + whole - 1L) / whole
  "\{length}, loud from \{hundredths_text(from)} to \{hundredths_text(until)} (\{short_seconds(loud_until - loud_from)}), peak \{fixed(db, 1)} dB"
}

///|
/// Read a sample as `Job::load` does, only to measure it.
pub async fn measure(
  sample : @sound.Sample,
  read_sample : async (String) -> (Bytes, @sample_assets.ChannelPolicy)?,
) -> Profile {
  PCM::read(sample, read_sample).measure()
}

///|
/// Samples by name, with what they are and how they sound, or why they cannot be
/// read.
pub fn sample_lines(
  title : String,
  samples : Array[(String, String, Result[Profile, String])],
) -> Array[String] {
  let rows = samples.map(each => {
    let (name, description, heard) = each
    match heard {
      Ok(profile) => (name, description, profile.to_text())
      Err(reason) => (name, "", reason)
    }
  })
  let width = (texts : Iter[String]) => {
    texts.map(text => text.length()).fold(init=0, @cmp.maximum)
  }
  let names = width(rows.iter().map(row => row.0))
  let descriptions = width(rows.iter().map(row => row.1))
  [
    title,
    "The part from .. to is what .begin and .end take. Played backwards, a note starts at .end:",
    "set it one note's length after the start of that part, and no later than its end.",
    ..rows.map(row => {
      let (name, description, text) = row
      let description = if description == "" {
        ""
      } else {
        "\{description.pad_end(descriptions, ' ')}  "
      }
      "  \{name.pad_end(names, ' ')}  \{description}\{text}"
    }),
  ]
}
