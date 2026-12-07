///|
pub const RATE : Int32 = 48000

///|
pub const BLOCK : Int32 = 128

///|
const LOOP_GAIN : Double = 0.3

///|
const MAX_TAIL_SECONDS : Double = 3600.0

///|
pub struct Cycles {
  priv count : Int32
}

///|
#derive(Eq, @debug.Debug)
pub(all) suberror NotPositive {
  NotPositive
}

///|
pub fn NotPositive::message(_ : NotPositive) -> String {
  "expected a positive integer"
}

///|
pub fn Cycles::Cycles(count : Int32) -> Cycles raise NotPositive {
  guard count > 0 else { raise NotPositive }
  { count, }
}

///|
pub struct Tail {
  priv frames : Int64
}

///|
#derive(Eq, @debug.Debug)
pub(all) suberror TailOutOfRange {
  TailOutOfRange
}

///|
pub fn TailOutOfRange::message(_ : TailOutOfRange) -> String {
  "expected seconds from 0 to \{MAX_TAIL_SECONDS.to_int()}"
}

///|
pub fn Tail::Tail(seconds : Double) -> Tail raise TailOutOfRange {
  guard seconds >= 0.0 && seconds <= MAX_TAIL_SECONDS else {
    raise TailOutOfRange
  }
  { frames: (seconds * RATE.to_double()).round().to_int64(), }
}

///|
pub fn Tail::frames(self : Tail) -> Int64 {
  self.frames
}

///|
#derive(Eq, @debug.Debug)
pub(all) struct Section {
  part : String
  name : String
  start : Int32
  end : Int32
  stats : Stats
}

///|
#derive(Eq, @debug.Debug)
pub(all) struct Layer {
  name : String
  stats : Stats
  sections : Array[Stats]
}

///|
pub struct Rendering {
  kind : @player.ScoreKind
  bpm : Double
  samples : ReadOnlyArray[Double]
  stats : Stats
  sections : Array[Section]
  layers : Array[Layer]
}

///|
pub enum Outcome {
  Refused(@check.Refusal)
  Rendered(Rendering)
}

///|
#derive(@debug.Debug)
pub(all) suberror RenderFailure {
  Unreadable(@check.UnreadableSource)
  Endless
  PastTransport(@pattern.Rational)
  MissingSample(@score.Sample)
  UndecodableSample(@score.Sample, @flac.FlacError)
  UnusableSample(@score.Sample, @sounds.SampleRefused)
  UnloadableBank(@sounds.SampleRefused)
  Unplayable(@offline.RenderError)
  TooLong
  Unencodable(@wav.WavError)
}

///|
pub fn RenderFailure::message(self : RenderFailure) -> String {
  match self {
    Unreadable(error) => error.message()
    Endless => "the score does not end: pass --cycles"
    PastTransport(cycle) => "cycle \{cycle} is past the end of the transport"
    MissingSample(sample) => "missing sample '\{sample.name()}'"
    UndecodableSample(sample, error) =>
      "cannot decode sample '\{sample.name()}': \{@debug.to_string(error)}"
    UnusableSample(sample, error) =>
      "cannot use sample '\{sample.name()}': \{error}"
    UnloadableBank(error) => "cannot load the samples: \{error}"
    Unplayable(error) => error.message()
    TooLong => "the render is longer than one array of samples holds"
    Unencodable(error) => "cannot encode WAV: \{@debug.to_string(error)}"
  }
}

///|
pub fn render(
  text : String,
  bank : Map[String, Bytes],
  cycles? : Cycles,
  tail~ : Tail,
  layers~ : Bool = false,
) -> Outcome raise RenderFailure {
  let store = sample_store(bank)
  let player = player_with(store)
  let verdict = @check.check(text, player) catch {
    error => raise Unreadable(error)
  }
  let (cue, outline, declarations) = match verdict {
    Accepted(cue, outline~, declarations~, ..) => (cue, outline, declarations)
    Refused(refusal) => return Refused(refusal)
  }
  let score = cue.score()
  let end_cycle = match cycles {
    Some(cycles) => @pattern.Rational::from_int(cycles.count)
    None => score.end().unwrap_or_else(() => raise Endless)
  }
  guard player.sample_at(score, end_cycle) is Some(end_frame) else {
    raise PastTransport(end_cycle)
  }
  let frames = end_frame + tail.frames
  let (samples, onsets) = play(player, cue, frames)
  let sections = sections_of(player, score, outline, samples, onsets)
  let rendered_layers = if layers {
    solo_layers(text, declarations, store, frames).map(layer => {
      let (name, layer_samples, layer_onsets) = layer
      {
        name,
        stats: stats_between(
          layer_samples,
          layer_onsets,
          0,
          layer_samples.length() / 2,
        ),
        sections: sections.map(s => {
          stats_between(layer_samples, layer_onsets, s.start, s.end)
        }),
      }
    })
  } else {
    []
  }
  Rendered({
    kind: score.kind(),
    bpm: score.bpm(),
    samples,
    stats: stats_between(samples, onsets, 0, samples.length() / 2),
    sections,
    layers: rendered_layers,
  })
}

///|
pub fn Rendering::wav(self : Rendering) -> Bytes raise RenderFailure {
  @wav.encode(
    format=IeeeF32,
    sample_rate=RATE,
    channels=2,
    samples=self.samples[:],
  ) catch {
    error => raise Unencodable(error)
  }
}

///|
fn sample_store(
  bank : Map[String, Bytes],
) -> @moondsp.SampleStore raise RenderFailure {
  let recordings = @sounds.recorded().map(sample => {
    guard bank.get(sample.name()) is Some(bytes) else {
      raise MissingSample(sample)
    }
    let flac = @flac.decode(bytes) catch {
      error => raise UndecodableSample(sample, error)
    }
    let recording = @sounds.Recording(
      flac.samples()[:],
      sample_rate=flac.sample_rate(),
      channels=flac.channels(),
    ) catch {
      error => raise UnusableSample(sample, error)
    }
    (sample, recording)
  })
  let store = @moondsp.SampleStore(
    entries=@score.Sample::all().length(),
    max_length=30 * RATE,
    capacity=8388608,
  )
  let rate = @moondsp.SampleRate(RATE.to_double()) catch {
    error => abort("\{RATE} Hz: \{error}")
  }
  @sounds.load_bank(store, rate, recordings) catch {
    error => raise UnloadableBank(error)
  }
  store
}

///|
fn player_with(store : @moondsp.SampleStore) -> @player.Player {
  let player = try {
    let rate = @moondsp.SampleRate(RATE.to_double())
    let context = @moondsp.DspContext(
      sample_rate=rate,
      block_size=BLOCK,
      samples=store,
    )
    @player.Player(context, @sounds.standard())
  } catch {
    error => abort("\{RATE} Hz in \{BLOCK}-frame blocks: \{error}")
  }
  guard player.set_gain(LOOP_GAIN) else { abort("the loop gain is in 0..1") }
  player
}

///|
fn stats_between(
  samples : ReadOnlyArray[Double],
  onsets : Array[Int32],
  start : Int32,
  end : Int32,
) -> Stats {
  Stats::of(
    samples[start * 2:end * 2],
    onsets=onsets.filter(at => at >= start && at < end).length(),
  )
}

///|
fn play(
  player : @player.Player,
  cue : @player.Cue,
  frames : Int64,
) -> (ReadOnlyArray[Double], Array[Int32]) raise RenderFailure {
  let onsets = []
  player.observe_onsets(Some((at, _) => onsets.push(at.to_int())))
  let frames = @offline.Frames(frames) catch { _ => raise TooLong }
  let samples = @offline.render(cue, frames) catch {
    error => raise Unplayable(error)
  }
  (samples, onsets)
}

///|
fn sections_of(
  player : @player.Player,
  score : @player.Score,
  outline : Array[@mini.PartOutline],
  samples : ReadOnlyArray[Double],
  onsets : Array[Int32],
) -> Array[Section] {
  let frames = samples.length() / 2
  let at = (cycle : @pattern.Rational) => {
    match player.sample_at(score, cycle) {
      Some(frame) =>
        @cmp.maximum(0L, @cmp.minimum(frame, frames.to_int64())).to_int()
      None => frames
    }
  }
  let sections = []
  for part in outline {
    let start = at(part.span.begin)
    guard start < frames else { break }
    let end = at(part.span.end_)
    sections.push({
      part: part.name,
      name: part.section,
      start,
      end,
      stats: stats_between(samples, onsets, start, end),
    })
  }
  sections
}
