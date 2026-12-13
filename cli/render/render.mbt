///|
pub using @limits {
  RATE,
  type Cycles,
  type NotPositive,
  type PeakTarget,
  type PeakTargetOutOfRange,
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
  samples : ArrayView[Float]
  stats : Stats
  sections : Array[Section]
  layers : Array[Layer]
  priv repeats : Bool
}

///|
#derive(@debug.Debug)
pub(all) suberror RenderFailure {
  Refused(@check.Refusal)
  Unreadable(@check.UnreadableSource)
  Endless
  PastTransport(@time.Rational)
  MissingSample(@sound.Sample)
  UndecodableSample(@sound.Sample, @flac.FlacError)
  UnusableSample(@sound.Sample, @sounds.SampleRefused)
  UnloadableBank(@sounds.SampleRefused)
  Unplayable(@player.FaultReason)
  UncuedSolo(String, @player.AdmissionError)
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
    TooManyOnsets(limit) => "event export exceeds \{limit} onsets in one block"
    InvalidOnset(seq) =>
      "invalid sample order or non-finite pitch at onset \{seq}"
    NoNormalizablePeak =>
      "cannot normalize a render without a finite nonzero sample peak"
    Unencodable(error) => "cannot encode WAV: \{@debug.to_string(error)}"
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
}

///|
/// Each call owns its player. The optional sink receives one main-mix onset
/// JSON object (without LF) at a time, only between completed blocks.
/// Discard staged output if rendering, layer analysis or writing fails.
pub async fn render(
  text : String,
  bank : Map[String, Bytes],
  cycles? : Cycles,
  tail~ : Tail,
  layers~ : Bool = false,
  on_onset_json? : async (String) -> Unit,
) -> Rendering {
  let job = prepare(text, bank, cycles?, tail~, layers~)
  let (samples, counts) = match on_onset_json {
    None => job.play(job.cue)
    Some(emit) => {
      let block = OnsetBlock()
      let counts = job.observe(Some(block))
      defer job.player.observe_onsets(None)
      let samples = @offline.render_with_blocks(job.cue, job.spec.frames, () => {
        if block.used > 0 {
          block.drain(counts.total, emit)
        }
      }) catch {
        @offline.Faulted(reason) => raise Unplayable(reason)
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
  bank : Map[String, Bytes],
  cycles? : Cycles,
  tail~ : Tail,
  layers~ : Bool = false,
) -> OfflineRender raise RenderFailure {
  let store = sample_store(bank)
  let player = player_with(store)
  let verdict = @check.check(text, player) catch {
    error => raise Unreadable(error)
  }
  let accepted = match verdict {
    Accepted(accepted) => accepted
    Refused(refusal) => raise Refused(refusal)
  }
  OfflineRender(accepted, cycles?, tail~, layers~)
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
  )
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
    max_entries=@sound.Catalog::standard().samples().to_owned().length(),
    max_samples_per_entry=30 * RATE,
    total_sample_capacity=8388608,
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
fn OfflineRender::observe(
  self : OfflineRender,
  events : OnsetBlock?,
) -> OnsetCounts {
  let parts = self.spec.first_pass
  let limit = self.spec.frames.count().to_int64()
  let n = parts.length()
  let counts : OnsetCounts = { total: 0, sections: FixedArray::make(n, 0), }
  self.player.observe_onsets(
    Some((at, event) => {
      // The last process() can dispatch beyond the frames copied to the WAV.
      guard at >= 0L && at < limit else { return }
      if events is Some(buffer) {
        buffer.record(at.to_int(), event.event().value.sound)
      }
      counts.total += 1
      for i in 0..<n {
        if parts[i].window.contains(at) {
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
  let samples = @offline.render(cue, self.spec.frames) catch {
    Faulted(reason) => raise Unplayable(reason)
  }
  (samples, counts)
}
