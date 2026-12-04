///|
pub const RATE : Int32 = 48000

///|
const BLOCK : Int32 = 128

///|
const LOOP_GAIN : Double = 0.3

///|
#derive(Eq, @debug.Debug)
pub(all) struct Section {
  part : String
  name : String
  start : Int32
  end : Int32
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
  section_stats : Array[Stats]
  layers : Array[Layer]
}

///|
pub enum Outcome {
  Refused(@check.Report)
  Rendered(Rendering)
}

///|
#derive(Eq, @debug.Debug)
pub(all) suberror RenderFailure {
  RenderFailure(String)
}

///|
pub fn RenderFailure::message(self : RenderFailure) -> String {
  let RenderFailure(message) = self
  message
}

///|
pub fn render(
  text : String,
  bank : Map[String, Bytes],
  cycles? : Int32,
  tail_seconds~ : Double,
  layers~ : Bool,
) -> Outcome raise RenderFailure {
  let report = @check.check(text, sample_rate=RATE, block_size=BLOCK) catch {
    error => raise RenderFailure(error.message())
  }
  guard report.verdict is Accepted(kind~, bpm~) else { return Refused(report) }
  let store = sample_store(bank)
  let (player, score) = prepare(text, store)
  let end_cycle = match cycles {
    Some(n) => @pattern.Rational::from_int(n)
    None =>
      score
      .end()
      .unwrap_or_else(() => {
        raise RenderFailure("the score does not end: pass --cycles")
      })
  }
  guard player.sample_at(score, end_cycle) is Some(end_frame) else {
    raise RenderFailure("cycle \{end_cycle} is past the end of the transport")
  }
  let frames = end_frame + (tail_seconds * RATE.to_double()).round().to_int64()
  let (samples, onsets) = play(player, score, frames)
  let sections = sections_of(text, player, score, frames.to_int())
  let measure = (samples : ReadOnlyArray[Double], onsets : Array[Int32]) => {
    sections.map(s => stats_between(samples, onsets, s.start, s.end))
  }
  let whole = (samples : ReadOnlyArray[Double], onsets : Array[Int32]) => {
    stats_between(samples, onsets, 0, samples.length() / 2)
  }
  let layers = if layers {
    solo_layers(text, store, frames).map(layer => {
      let (name, samples, onsets) = layer
      {
        name,
        stats: whole(samples, onsets),
        sections: measure(samples, onsets),
      }
    })
  } else {
    []
  }
  Rendered({
    kind,
    bpm,
    samples,
    stats: whole(samples, onsets),
    sections,
    section_stats: measure(samples, onsets),
    layers,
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
    error =>
      raise RenderFailure("cannot encode WAV: \{@debug.to_string(error)}")
  }
}

///|
fn sample_store(
  bank : Map[String, Bytes],
) -> @moondsp.SampleStore raise RenderFailure {
  let recordings = @sounds.recorded().map(sample => {
    guard bank.get(sample.name()) is Some(bytes) else {
      raise RenderFailure("missing sample '\{sample.name()}'")
    }
    let flac = @flac.decode(bytes) catch {
      error =>
        raise RenderFailure(
          "cannot decode sample '\{sample.name()}': \{@debug.to_string(error)}",
        )
    }
    let recording = @sounds.Recording(
      flac.samples()[:],
      sample_rate=flac.sample_rate(),
      channels=flac.channels(),
    ) catch {
      error =>
        raise RenderFailure("cannot use sample '\{sample.name()}': \{error}")
    }
    (sample, recording)
  })
  let store = @moondsp.SampleStore(
    entries=@score.Sample::all().length(),
    max_length=30 * RATE,
    capacity=8388608,
  )
  @sounds.load_bank(store, @moondsp.SampleRate(RATE.to_double()), recordings) catch {
    error => raise RenderFailure("cannot load the samples: \{error}")
  }
  store
}

///|
fn prepare(
  text : String,
  store : @moondsp.SampleStore,
) -> (@player.Player, @player.Score) raise RenderFailure {
  try {
    let player = @player.Player(
      @moondsp.DspContext(
        sample_rate=@moondsp.SampleRate(RATE.to_double()),
        block_size=BLOCK,
        samples=store,
      ),
      @sounds.standard(),
    )
    player.set_gain(LOOP_GAIN)
    (player, player.compile(@mini.PlaybackInput::text(text)))
  } catch {
    error => raise RenderFailure("cannot prepare the score: \{error}")
  }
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
  score : @player.Score,
  frames : Int64,
) -> (ReadOnlyArray[Double], Array[Int32]) raise RenderFailure {
  let onsets = []
  player.observe_onsets(Some((at, _) => onsets.push(at.to_int())))
  let samples = @offline.render(player, score, @offline.Frames(frames)) catch {
    @offline.RenderError::Admission(error) =>
      raise RenderFailure(error.message())
    @offline.RenderError::Faulted(reason) =>
      raise RenderFailure(reason.message())
    _ =>
      raise RenderFailure(
        "the render is longer than one array of samples holds",
      )
  }
  (samples, onsets)
}

///|
fn sections_of(
  text : String,
  player : @player.Player,
  score : @player.Score,
  frames : Int32,
) -> Array[Section] raise RenderFailure {
  let compiled = @mini.PlaybackInput::text(text).lower() catch {
    error => raise RenderFailure("cannot read the arrangement: \{error}")
  }
  guard compiled.material() is Song(song, _) else { return [] }
  let at = (cycle : @pattern.Rational) => {
    player
    .sample_at(score, cycle)
    .map(frame => @cmp.minimum(frame.to_int(), frames))
    .unwrap_or(frames)
  }
  song
  .occurrences()
  .iter()
  .map(occurrence => {
    part: occurrence.id().value(),
    name: {
      let id = occurrence.section().id().value()
      id.strip_prefix("section:").map(n => n.to_owned()).unwrap_or(id)
    },
    start: at(occurrence.start()),
    end: at(occurrence.end_()),
  })
  .collect()
}

///|
fn accepted(text : String) -> Bool {
  try (
    @check.check(text, sample_rate=RATE, block_size=BLOCK).verdict
    is Accepted(..)
  ) catch {
    _ => false
  }
}

///|
fn solo_layers(
  text : String,
  store : @moondsp.SampleStore,
  frames : Int64,
) -> Array[(String, ReadOnlyArray[Double], Array[Int32])] raise RenderFailure {
  let all = bindings(text)
  let sounding = all.filter(b => {
    b.references.is_empty() && accepted(silence(text, [b]))
  })
  let render_text = (source : String) => {
    let (player, score) = prepare(source, store)
    play(player, score, frames)
  }
  let layers = sounding.map(layer => {
    let others = sounding.filter(b => b.name != layer.name)
    let (samples, onsets) = render_text(silence(text, others))
    (layer.name, samples, onsets)
  })
  let (rest, rest_onsets) = render_text(silence(text, sounding))
  if Stats::of(rest[:], onsets=rest_onsets.length()).peak > 0.0 {
    layers.push(("(rest)", rest, rest_onsets))
  }
  layers
}
