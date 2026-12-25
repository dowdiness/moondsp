///|
pub using @limits {
  RATE,
  type Cycles,
  type NotPositive,
  type PeakTarget,
  type PeakTargetOutOfRange,
}

///|
pub using @plan {type Extent}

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
  cycles : @time.Span
  stats : Stats
}

///|
pub struct Rendering {
  kind : @player.ScoreKind
  bpm : Double
  samples : ArrayView[Float]
  tail_frames : Int32
  extent : @plan.Extent
  /// Whether a sound, or a voice that may sound again, was left at the longest
  /// ring allowed.
  cut_ringing : Bool
  /// Over the score, without its ring.
  stats : Stats
  /// Over everything written.
  whole : Written
  budgets : Array[@mini.BudgetUse]
  priv text : String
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
  PastTransport(@time.Rational)
  MissingSample(@sound.Sample)
  UndecodableSample(@sound.Sample, @flac.FlacError)
  UnusableSample(@sound.Sample, @sounds.SampleRefused)
  InvalidRecording(@sound.Sample, String)
  UnloadableBank(@sounds.SampleRefused)
  Start(@player.StartError)
  Unplayable(@player.FaultReason)
  RejectedNotes(Int32)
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
      "the catalog contains instruments that are not in the sound bank"
    PastTransport(cycle) => "cycle \{cycle} is past the end of the transport"
    MissingSample(sample) => "missing sample '\{sample.sound.name()}'"
    UndecodableSample(sample, error) =>
      "cannot decode sample '\{sample.sound.name()}': \{@debug.to_string(error)}"
    InvalidRecording(sample, reason) =>
      "cannot use sample '\{sample.sound.name()}': \{reason}"
    UnusableSample(sample, error) =>
      "cannot use sample '\{sample.sound.name()}': \{error}"
    UnloadableBank(error) => "cannot load the samples: \{error}"
    Start(error) => "\{error}"
    Unplayable(error) => "\{error}"
    RejectedNotes(n) => "\{@offline.RenderError::RejectedNotes(n)}"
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
priv struct OfflineRender {
  player : @player.Player
  cue : @player.Cue
  spec : @plan.RenderSpec
  accepted : @check.AcceptedScore
  text : String
}

///|
/// Each call owns its player. The optional sink receives one main-mix onset
/// JSON object (without LF) at a time, only between completed blocks.
/// With `cycles`, stop at exactly that length. Without, play a song once or a
/// loop for one pass, then let the sound ring until it is silent.
/// Discard staged output if rendering, layer analysis or writing fails.
pub async fn render(
  text : String,
  read_sample : async (String) -> (Bytes, @sample_assets.ChannelPolicy)?,
  sounds~ : @player.Sounds = @sounds.standard(),
  catalog~ : @sound.Catalog = sounds.catalog(),
  cycles? : Cycles,
  layers~ : Bool = false,
  on_onset_json? : async (String) -> Unit,
) -> Rendering {
  let store = generated_store(catalog)
  for sample in catalog.samples() {
    guard sample.waveform is Recorded else { continue }
    load(store, sample, read_sample(sample.sound.name()))
  }
  let job = prepare(text, store, sounds~, catalog~, cycles?, layers~)
  let events = on_onset_json.map(_ => OnsetBlock(job.cue.score().info))
  let performance = job.start(events?)
  defer performance.stop()
  while performance.next_block() {
    if on_onset_json is Some(emit) && events is Some(block) && block.used > 0 {
      block.drain(performance.onsets.total(), emit)
    }
  }
  performance.finish()
}

///|
fn prepare(
  text : String,
  store : @moondsp.SampleStore,
  sounds~ : @player.Sounds = @sounds.standard(),
  catalog~ : @sound.Catalog = sounds.catalog(),
  cycles? : Cycles,
  layers~ : Bool,
) -> OfflineRender raise RenderFailure {
  let player = player_with(store, sounds~, catalog~)
  let verdict = @check.check(text, player) catch {
    error => raise Unreadable(error)
  }
  let accepted = match verdict {
    Accepted(accepted) => accepted
    Refused(refusal) => raise Refused(refusal)
  }
  OfflineRender(accepted, text, cycles?, layers~)
}

///|
fn OfflineRender::OfflineRender(
  accepted : @check.AcceptedScore,
  text : String,
  cycles? : Cycles,
  layers~ : Bool,
) -> OfflineRender raise RenderFailure {
  let { player, cue, .. } = accepted
  let score = cue.score()
  let rate = @transport.SampleRate(RATE.to_double()) catch {
    _ => abort("invalid offline sample rate: \{RATE} Hz")
  }
  let spec = @plan.RenderSpec(score.info, score.tempo(), rate, cycles?, layers~) catch {
    @plan.PastTransport(cycle) => raise PastTransport(cycle)
    @plan.TooLong => raise TooLong
  }
  { player, cue, spec, accepted, text, }
}

///|
/// The one time the score plays. Everything reported is measured from it.
priv struct Performance {
  job : OfflineRender
  take : @take.Take
  onsets : OnsetCounts
  meter : Meter
  ring : Ring
}

///|
/// `events` receives each onset. Call `stop` when done, however it ends.
fn OfflineRender::start(
  self : OfflineRender,
  events? : OnsetBlock,
) -> Performance raise RenderFailure {
  let { player, cue, spec, .. } = self
  let onsets = OnsetCounts(cuts(spec))
  let meter = Meter(spec)
  cue.start() catch {
    error => raise RenderFailure::Start(error)
  }
  player.observe_onsets(
    Some((at, onset) => {
      if events is Some(block) {
        block.record(at.to_int(), onset)
      }
      onsets.add(at.to_int())
      meter.onset(at.to_int(), onset)
    }),
  )
  let ring = Ring(spec.window.onsets_until)
  if !meter.layers.is_empty() {
    observe_voices(player, meter, ring)
  }
  {
    job: self,
    take: @take.Take(player, Export(spec.window)),
    onsets,
    meter,
    ring,
  }
}

///|
/// Render one block. False once the render is complete.
fn Performance::next_block(self : Performance) -> Bool raise RenderFailure {
  let before = self.take.written()
  if before == self.ring.body {
    observe_voices(self.job.player, self.meter, self.ring)
  }
  let rendered = self.take.next_block() catch {
    error => raise RenderFailure::from_take(error)
  }
  let written = self.take.written()
  self.meter.end_block(written - before)
  if rendered {
    self.ring.hear(before, self.job.player.output())
  }
  rendered && !self.ring.is_over(written)
}

///|
fn observe_voices(player : @player.Player, meter : Meter, ring : Ring) -> Unit {
  player.observe_voices(
    Some((offset, onset, slice) => {
      ring.sounding = true
      meter.voice(offset, onset, slice)
    }),
  )
}

///|
fn Performance::stop(self : Performance) -> Unit {
  self.job.player.observe_onsets(None)
  self.job.player.observe_voices(None)
}

///|
fn Performance::finish(self : Performance) -> Rendering raise RenderFailure {
  let { cue, spec, accepted, text, .. } = self.job
  let ring = self.ring
  let cut_ringing = spec.window.tail_frames() > 0 &&
    !ring.is_over(self.take.written())
  let frames = ring.audible_until
  let samples = self.take.finish(frames~) catch {
    error => raise RenderFailure::from_take(error)
  }
  let sections = spec.first_pass.map(run => {
    let { start, end, } = run.window
    {
      part: run.part.name,
      part_id: run.part.id,
      name: run.part.section,
      repetition: run.repetition,
      start,
      end,
      cycles: @time.Span(
        run.part.span.start,
        @cmp.minimum(run.part.span.end, spec.extent.cycles()),
      ),
      stats: Stats::analyze(
        samples[start * 2:end * 2],
        onsets=self.onsets.between(start, end),
      ),
    }
  })
  {
    kind: cue.score().kind(),
    bpm: spec.tempo.bpm(),
    samples,
    tail_frames: frames - ring.body,
    extent: spec.extent,
    cut_ringing,
    stats: Stats::analyze(samples[:ring.body * 2], onsets=self.onsets.total()),
    whole: Written::measure(samples),
    budgets: accepted.budgets,
    text,
    sections: sections[:],
    layers: self.meter.finish()[:],
    warnings: accepted.warnings,
    repeats: spec.repeats(),
  }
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
  sample : @sound.Sample,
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
  sounds~ : @player.Sounds = @sounds.standard(),
  catalog~ : @sound.Catalog = sounds.catalog(),
) -> @player.Player raise RenderFailure {
  let player = try {
    let rate = @moondsp.SampleRate(RATE.to_double())
    let context = @moondsp.DspContext(
      sample_rate=rate,
      block_size=BLOCK,
      samples=store,
    )
    @player.Player(context, sounds, catalog~)
  } catch {
    @player.SetupError::IncompatibleCatalog => raise IncompatibleCatalog
    error => abort("\{RATE} Hz in \{BLOCK}-frame blocks: \{error}")
  }
  guard player.set_gain(LOOP_GAIN) else { abort("the loop gain is in 0..1") }
  player
}

///|
/// The whole file, with its ring.
#derive(Eq, @debug.Debug)
pub struct Written {
  frames : Int32
  peak : Double
  clipped : Int32
}

///|
fn Written::measure(samples : ArrayView[Float]) -> Written {
  let (peak, clipped) = for sample in samples; peak = 0.0, clipped = 0 {
    let x = sample.to_double().abs()
    continue peak.max(x), if x > 1.0 { clipped + 1 } else { clipped }
  } nobreak {
    (peak, clipped)
  }
  { frames: samples.length() / 2, peak, clipped, }
}
