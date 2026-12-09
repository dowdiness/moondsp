///|
pub using @limits {
  RATE,
  type Cycles,
  type NotPositive,
  type Tail,
  type TailOutOfRange,
}

///|
pub const BLOCK : Int32 = 128

///|
const LOOP_GAIN : Double = 0.3

///|
#derive(Eq, @debug.Debug)
pub(all) struct Section {
  part : String
  part_id : @identity.OccurrenceId
  name : String
  repetition : Int64
  start : Int32
  end : Int32
  stats : Stats
}

///|
#derive(Eq, @debug.Debug)
pub struct Layer {
  priv definition : String?
  stats : Stats
  sections : ArrayView[LayerSection]
  priv silent_parts : Array[@plan.PartRun]
}

///|
#derive(Eq, @debug.Debug)
pub struct LayerSection {
  referenced : Bool
  stats : Stats
}

///|
pub struct Rendering {
  kind : @player.ScoreKind
  bpm : Double
  samples : ReadOnlyArray[Float]
  stats : Stats
  sections : Array[Section]
  layers : Array[Layer]
  priv repeats : Bool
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
  Unplayable(@player.FaultReason)
  UncuedSolo(String, @player.AdmissionError)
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
    UncuedSolo(name, error) => "cannot cue solo '\{name}': \{error.message()}"
    TooLong => "the render is longer than one array of samples holds"
    Unencodable(error) => "cannot encode WAV: \{@debug.to_string(error)}"
  }
}

///|
priv struct OnsetCounts {
  total : Int32
  sections : FixedArray[Int32]
}

///|
priv struct OfflineRender {
  player : @player.Player
  cue : @player.Cue
  spec : @plan.RenderSpec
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
  let accepted = match verdict {
    Accepted(accepted) => accepted
    Refused(refusal) => return Refused(refusal)
  }
  Rendered(OfflineRender(accepted, cycles?, tail~, layers~).run())
}

///|
fn OfflineRender::OfflineRender(
  accepted : @check.AcceptedScore,
  cycles? : Cycles,
  tail~ : Tail,
  layers~ : Bool = false,
) -> OfflineRender raise RenderFailure {
  let { player, cue, playable, .. } = accepted
  let score = cue.score()
  let rate = @transport.SampleRate(RATE.to_double()) catch {
    _ => abort("invalid offline sample rate: \{RATE} Hz")
  }
  let spec = @plan.RenderSpec(
    playable,
    score.tempo(),
    rate,
    score.end(),
    cycles?,
    tail~,
    layers~,
  ) catch {
    @plan.Endless => raise Endless
    @plan.PastTransport(cycle) => raise PastTransport(cycle)
    @plan.TooLong => raise TooLong
  }
  { player, cue, spec, }
}

///|
fn OfflineRender::run(self : OfflineRender) -> Rendering raise RenderFailure {
  let (samples, onsets) = self.play(self.cue)
  rendering_from(
    self.spec,
    self.cue.score().kind(),
    samples,
    onsets,
    self.solo_layers(),
  )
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
fn OfflineRender::play(
  self : OfflineRender,
  cue : @player.Cue,
) -> (ReadOnlyArray[Float], OnsetCounts) raise RenderFailure {
  let player = self.player
  let parts = self.spec.first_pass
  let frames = self.spec.frames
  let limit = frames.count().to_int64()
  let n = parts.length()
  let section_counts = FixedArray::make(n, 0)
  let total_count = FixedArray::make(1, 0)
  player.observe_onsets(
    Some((at, _) => {
      if at >= 0L && at < limit {
        total_count[0] += 1
      }
      for i in 0..<n {
        if parts[i].window.contains(at) {
          section_counts[i] += 1
        }
      }
    }),
  )
  let samples = @offline.render(cue, frames) catch {
    Faulted(reason) => {
      player.observe_onsets(None)
      raise Unplayable(reason)
    }
  }
  player.observe_onsets(None)
  (samples, { total: total_count[0], sections: section_counts, })
}
