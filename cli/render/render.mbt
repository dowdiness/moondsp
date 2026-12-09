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
  samples : ReadOnlyArray[Float]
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
  PastTransport(@time.Rational)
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
priv struct SectionSpan {
  part : String
  name : String
  start : Int32
  end : Int32
}

///|
priv struct OnsetCounts {
  total : Int32
  sections : FixedArray[Int32]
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
    Some(cycles) => @time.Rational::from_int(cycles.count)
    None => score.end().unwrap_or_else(() => raise Endless)
  }
  guard player.sample_at(score, end_cycle) is Some(end_frame) else {
    raise PastTransport(end_cycle)
  }
  let frames = end_frame + tail.frames
  let _ = @offline.Frames(frames) catch { _ => raise TooLong }
  let spans = section_spans(player, score, outline, frames.to_int())
  let (samples, onsets) = play(player, cue, frames, spans~)
  let sections = spans.mapi((i, span) => {
    part: span.part,
    name: span.name,
    start: span.start,
    end: span.end,
    stats: Stats::of(
      samples[span.start * 2:span.end * 2],
      onsets=onsets.sections[i],
    ),
  })
  let rendered_layers = if layers {
    solo_layers(text, declarations, store, frames, spans~).map(layer => {
      let (name, layer_samples, layer_onsets) = layer
      {
        name,
        stats: Stats::of(layer_samples[:], onsets=layer_onsets.total),
        sections: spans.mapi((i, s) => {
          Stats::of(
            layer_samples[s.start * 2:s.end * 2],
            onsets=layer_onsets.sections[i],
          )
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
    stats: Stats::of(samples[:], onsets=onsets.total),
    sections,
    layers: rendered_layers,
  })
}

///|
pub fn Rendering::wav(self : Rendering) -> Bytes raise RenderFailure {
  @wav.encode_from_float(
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
  let recorded = @sounds.recorded()
  for sample in recorded {
    guard bank.contains(sample.name()) else { raise MissingSample(sample) }
  }
  let recordings = recorded.map(sample => {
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
fn play(
  player : @player.Player,
  cue : @player.Cue,
  frames : Int64,
  spans~ : Array[SectionSpan] = [],
) -> (ReadOnlyArray[Float], OnsetCounts) raise RenderFailure {
  let frame_count = @offline.Frames(frames) catch { _ => raise TooLong }
  let n = spans.length()
  let starts = FixedArray::makei(n, i => spans[i].start.to_int64())
  let ends = FixedArray::makei(n, i => spans[i].end.to_int64())
  let section_counts = FixedArray::make(n, 0)
  let total_count = FixedArray::make(1, 0)
  player.observe_onsets(
    Some((at, _) => {
      if at >= 0L && at < frames {
        total_count[0] += 1
      }
      for i in 0..<n {
        if at >= starts[i] && at < ends[i] {
          section_counts[i] += 1
        }
      }
    }),
  )
  let samples = @offline.render(cue, frame_count) catch {
    error => {
      player.observe_onsets(None)
      raise Unplayable(error)
    }
  }
  player.observe_onsets(None)
  (samples, { total: total_count[0], sections: section_counts, })
}

///|
fn section_spans(
  player : @player.Player,
  score : @player.Score,
  outline : Array[@mini.PartOutline],
  frames : Int32,
) -> Array[SectionSpan] {
  let at = (cycle : @time.Rational) => {
    match player.sample_at(score, cycle) {
      Some(frame) =>
        @cmp.maximum(0L, @cmp.minimum(frame, frames.to_int64())).to_int()
      None => frames
    }
  }
  let spans = []
  for part in outline {
    let start = at(part.span.begin)
    guard start < frames else { break }
    let end = at(part.span.end_)
    spans.push({ part: part.name, name: part.section, start, end, })
  }
  spans
}
