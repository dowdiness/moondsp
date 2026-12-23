///|
pub using @limits {
  RATE,
  type Cycles,
  type NotPositive,
  type PeakTarget,
  type PeakTargetOutOfRange,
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
  samples : ArrayView[Float]
  tail_frames : Int32
  stats : Stats
  sections : ArrayView[Section]
  layers : ArrayView[Layer]
  priv warnings : Array[@check.Warning]
  priv repeats : Bool
}

///|
#derive(@debug.Debug)
pub(all) suberror RenderFailure {
  Refused(@check.Refusal)
  Unreadable(@check.UnreadableSource)
  IncompatibleCatalog
  Endless
  PastTransport(@time.Rational)
  InvalidEnding(@offline.Ending)
  MissingSample(@sound.Sound)
  UndecodableSample(@sound.Sound, @flac.FlacError)
  UnusableSample(@sound.Sound, @sounds.SampleRefused)
  InvalidRecording(@sound.Sound, String)
  UnloadableBank(@sounds.SampleRefused)
  Start(@player.StartError)
  Unplayable(@player.FaultReason)
  RejectedNotes(Int32)
  UncuedSolo(String)
  TooLong
  TooManyOnsets(Int32)
  InvalidOnset(Int32)
  NoNormalizablePeak
  Unencodable(@wav.WavError)
}

///|
pub impl Show for RenderFailure with fn to_string(self) {
  match self {
    Refused(refusal) => refusal.message()
    Unreadable(error) => error.message()
    IncompatibleCatalog =>
      "the catalog contains instruments that are not in the standard sound bank"
    Endless => "the score does not end: pass --cycles"
    PastTransport(cycle) => "cycle \{cycle} is past the end of the transport"
    InvalidEnding(ending) => "\{@offline.RenderError::InvalidEnding(ending)}"
    MissingSample(sample) => "missing sample '\{sample.name()}'"
    UndecodableSample(sample, error) =>
      "cannot decode sample '\{sample.name()}': \{@debug.to_string(error)}"
    InvalidRecording(sample, reason) =>
      "cannot use sample '\{sample.name()}': \{reason}"
    UnusableSample(sample, error) =>
      "cannot use sample '\{sample.name()}': \{error}"
    UnloadableBank(error) => "cannot load the samples: \{error}"
    Start(error) => "\{error}"
    Unplayable(error) => "\{error}"
    RejectedNotes(n) => "\{@offline.RenderError::RejectedNotes(n)}"
    UncuedSolo(name) => "solo '\{name}' is outside the compiled score"
    TooLong => "the render is longer than one array of samples holds"
    TooManyOnsets(limit) => "event export exceeds \{limit} onsets in one block"
    InvalidOnset(seq) =>
      "invalid sample order or non-finite pitch at onset \{seq}"
    NoNormalizablePeak =>
      "cannot normalize a render without a finite nonzero sample peak"
    Unencodable(error) => "cannot encode WAV: \{@debug.to_string(error)}"
  }
}

///|
fn RenderFailure::from_take(error : @take.TakeError) -> RenderFailure {
  match error {
    Faulted(reason) => Unplayable(reason)
    RejectedNotes(n) => RejectedNotes(n)
  }
}

///|
priv struct OnsetCounts {
  mut total : Int32
  sections : FixedArray[Int32]
}

///|
priv struct OfflineRender {
  player : @player.Player
  cue : @player.Cue
  spec : @plan.RenderSpec
  warnings : Array[@check.Warning]
}

///|
/// Each call owns its player. The optional sink receives one main-mix onset
/// JSON object (without LF) at a time, only between completed blocks.
/// Cut (the default) stops at the requested length. LetRing records decay
/// alone and KeepPlaying also admits onsets during the extra time.
/// Discard staged output if rendering, layer analysis or writing fails.
pub async fn render(
  text : String,
  read_sample : async (String) -> (Bytes, @sample_assets.ChannelPolicy)?,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
  cycles? : Cycles,
  ending~ : @offline.Ending = Cut,
  layers~ : Bool = false,
  on_onset_json? : async (String) -> Unit,
) -> Rendering {
  let store = generated_store(catalog)
  for sample in catalog.samples() {
    guard sample.source is Sample(waveform=Recorded, ..) else { continue }
    load(store, sample, read_sample(sample.name()))
  }
  let job = prepare(text, store, catalog~, cycles?, ending~, layers~)
  let (samples, counts) = match on_onset_json {
    None => job.play(job.cue)
    Some(emit) => {
      let block = OnsetBlock(job.cue.score().info)
      let counts = job.observe(Some(block))
      defer job.player.observe_onsets(None)
      job.cue.start() catch {
        error => raise RenderFailure::Start(error)
      }
      let samples = @take.record_with_blocks(
        job.player,
        Export(job.spec.window),
        () => if block.used > 0 { block.drain(counts.total, emit) },
      ) catch {
        @take.TakeError::_ as error => raise RenderFailure::from_take(error)
        error => raise error
      }
      (samples, counts)
    }
  }
  job.finish(samples, counts)
}

///|
fn prepare(
  text : String,
  store : @moondsp.SampleStore,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
  cycles? : Cycles,
  ending~ : @offline.Ending,
  layers~ : Bool = false,
) -> OfflineRender raise RenderFailure {
  let player = player_with(store, catalog~)
  let verdict = @check.check(text, player) catch {
    error => raise Unreadable(error)
  }
  let accepted = match verdict {
    Accepted(accepted) => accepted
    Refused(refusal) => raise Refused(refusal)
  }
  OfflineRender(accepted, cycles?, ending~, layers~)
}

///|
fn OfflineRender::OfflineRender(
  accepted : @check.AcceptedScore,
  cycles? : Cycles,
  ending~ : @offline.Ending,
  layers~ : Bool = false,
) -> OfflineRender raise RenderFailure {
  let { player, cue, warnings, } = accepted
  let score = cue.score()
  let rate = @transport.SampleRate(RATE.to_double()) catch {
    _ => abort("invalid offline sample rate: \{RATE} Hz")
  }
  let spec = @plan.RenderSpec(
    score.info,
    score.tempo(),
    rate,
    cycles?,
    ending~,
    layers~,
  ) catch {
    @plan.Endless => raise Endless
    @plan.PastTransport(cycle) => raise PastTransport(cycle)
    @plan.InvalidEnding(ending) => raise InvalidEnding(ending)
    @plan.TooLong => raise TooLong
  }
  { player, cue, spec, warnings, }
}

///|
fn OfflineRender::finish(
  self : OfflineRender,
  samples : ArrayView[Float],
  onsets : OnsetCounts,
) -> Rendering raise RenderFailure {
  rendering_from(
    self.spec,
    self.cue.score().kind(),
    samples,
    onsets,
    self.solo_layers(),
    self.warnings,
  )
}

///|
fn generated_store(
  catalog : @sound.Catalog,
) -> @moondsp.SampleStore raise RenderFailure {
  let store = try! @moondsp.SampleStore(
    max_entries=catalog.samples().length(),
    max_frames=FrameCount(@sample_bank.MAX_FRAMES),
    capacity=ScalarCount(@sample_bank.STORE_SCALARS),
  )
  @sounds.load_generated(store, offline_rate(), samples=catalog.samples()) catch {
    error => raise UnloadableBank(error)
  }
  store
}

///|
fn offline_rate() -> @moondsp.SampleRate {
  @moondsp.SampleRate(RATE.to_double()) catch {
    error => abort("\{RATE} Hz: \{error}")
  }
}

///|
fn load(
  store : @moondsp.SampleStore,
  sample : @sound.Sound,
  source : (Bytes, @sample_assets.ChannelPolicy)?,
) -> Unit raise RenderFailure {
  guard source is Some((bytes, channels)) else { raise MissingSample(sample) }
  let rate = offline_rate()
  let (pcm, layout) = @sample_assets.prepare_pcm(
    bytes,
    rate,
    channels~,
    max_frames=FrameCount(@sample_bank.MAX_FRAMES),
  ) catch {
    InvalidFlac(error) => raise UndecodableSample(sample, error)
    InvalidRecording(reason) => raise InvalidRecording(sample, reason)
    TooManyFrames(_) => raise UnusableSample(sample, Limit(sample, Length))
  }
  @sounds.register_pcm(store, sample, pcm, layout~) catch {
    error => raise UnusableSample(sample, error)
  }
}

///|
fn player_with(
  store : @moondsp.SampleStore,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
) -> @player.Player raise RenderFailure {
  let player = try {
    let rate = @moondsp.SampleRate(RATE.to_double())
    let context = @moondsp.DspContext(
      sample_rate=rate,
      block_size=BLOCK,
      samples=store,
    )
    @player.Player(context, @sounds.standard(), catalog~)
  } catch {
    @player.SetupError::IncompatibleCatalog
    | @player.SetupError::ConflictingVoiceName(_) => raise IncompatibleCatalog
    error => abort("\{RATE} Hz in \{BLOCK}-frame blocks: \{error}")
  }
  guard player.set_gain(LOOP_GAIN) else { abort("the loop gain is in 0..1") }
  player
}

///|
fn OfflineRender::observe(
  self : OfflineRender,
  events : OnsetBlock?,
) -> OnsetCounts {
  let parts = self.spec.first_pass
  let n = parts.length()
  let counts : OnsetCounts = { total: 0, sections: FixedArray::make(n, 0), }
  self.player.observe_onsets(
    Some((at, event) => {
      if events is Some(buffer) {
        buffer.record(at.to_int(), event)
      }
      counts.total += 1
      let part_index = event.part_index()
      let repetition = event.repetition()
      for i in 0..<n {
        if parts[i].part_index == part_index &&
          parts[i].repetition == repetition {
          counts.sections[i] += 1
        }
      }
    }),
  )
  counts
}

///|
fn OfflineRender::play(
  self : OfflineRender,
  cue : @player.Cue,
) -> (ArrayView[Float], OnsetCounts) raise RenderFailure {
  let counts = self.observe(None)
  defer self.player.observe_onsets(None)
  cue.start() catch {
    error => raise RenderFailure::Start(error)
  }
  let samples = @take.record(cue.player, Export(self.spec.window)) catch {
    error => raise RenderFailure::from_take(error)
  }
  (samples, counts)
}
