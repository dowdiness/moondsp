///|
const RATE : Int32 = @check.RATE

///|
const BLOCK : Int32 = @check.BLOCK

///|
pub using @plan {type Extent}

///|
const LOOP_GAIN : Double = 0.3

///|
#derive(Eq, @debug.Debug)
pub(all) struct Section {
  part : String
  part_id : @identity.OccurrenceId
  name : String
  cycles : @time.Span
  stats : Stats
}

///|
pub struct Rendering {
  tail_frames : Int32
  extent : @plan.Extent
  /// Whether a sound, or a voice that may sound again, was left at the longest
  /// ring allowed.
  cut_ringing : Bool
  /// Over the score, without its ring.
  stats : Stats
  /// All that was heard, with the ring.
  whole : Sound
  priv accepted : @check.AcceptedScore
  sections : ArrayView[Section]
  layers : ArrayView[Layer]
  /// Whether sounds after a phrase were heard.
  priv has_effects : Bool
}

///|
#derive(@debug.Debug)
pub(all) suberror RenderFailure {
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
  NothingRepeats
  LoopTooLong
  /// How far the loudest sample is over, in dB.
  AboveFullScale(Double)
  NoNormalizablePeak
  Unencodable(@wav.WavError)
}

///|
pub impl Show for RenderFailure with fn to_string(self) {
  match self {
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
    TooManyOnsets(limit) => "more than \{limit} notes start in one block"
    InvalidOnset(seq) =>
      "invalid sample order or non-finite pitch at onset \{seq}"
    NothingRepeats =>
      "this score has no loop: no pass of it is played again the same way"
    LoopTooLong => "the loop is longer than one array of samples holds"
    AboveFullScale(over) =>
      "the WAV would go \{fixed(over, 1)} dB above full scale, so nothing is written: lower the gains, or add --normalize -1"
    NoNormalizablePeak => "there is no sound to normalize"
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
/// An accepted score, and what will be played of it.
struct Job {
  accepted : @check.AcceptedScore
  spec : @plan.RenderSpec
}

///|
pub fn Job::Job(accepted : @check.AcceptedScore) -> Job raise RenderFailure {
  let score = accepted.cue.score()
  let rate = @transport.SampleRate(RATE.to_double()) catch {
    _ => abort("invalid offline sample rate: \{RATE} Hz")
  }
  let spec = @plan.RenderSpec(score.info, score.tempo, rate) catch {
    @plan.PastTransport(cycle) => raise PastTransport(cycle)
    @plan.TooLong => raise TooLong
  }
  { accepted, spec, }
}

///|
/// Load the sounds the score plays, which every performance shares.
/// `read_sample` gives the file of a recording by name.
pub async fn Job::load(
  self : Job,
  read_sample : async (String) -> (Bytes, @sample_assets.ChannelPolicy)?,
) -> Unit {
  let { cue, store, .. } = self.accepted
  load_generated(store, cue.samples())
  for sample in cue.samples() {
    if sample.waveform is Recorded {
      load(store, sample, read_sample(sample.sound.name()))
    }
  }
}

///|
/// Play a song once or a loop for one pass, let the sound ring until it is
/// silent, and measure it. With `log`, also write down each note.
pub fn Job::play(
  self : Job,
  log~ : Bool = false,
) -> Rendering raise RenderFailure {
  let performance = self.start(log~)
  defer self.stop()
  while performance.next_block() {
    ()
  }
  performance.finish()
}

///|
/// Everything reported is measured from this one time through the score.
priv struct Performance {
  job : Job
  take : @take.Take
  onsets : OnsetCounts
  log : OnsetLog?
  meter : Meter
  ring : Ring
  mut has_effects : Bool
}

///|
/// Call `stop` when done, however it ends.
fn Job::start(self : Job, log~ : Bool) -> Performance raise RenderFailure {
  let { player, cue, .. } = self.accepted
  let spec = self.spec
  let onsets = OnsetCounts(cuts(spec))
  let log = if log {
    Some(OnsetLog(cue.score().info, from=0, until=spec.window.onsets_until))
  } else {
    None
  }
  let meter = Meter(spec)
  self.start_cue()
  player.observe_onsets(
    Some((at, onset) => {
      if log is Some(log) {
        log.record(at.to_int(), onset)
      }
      onsets.add(at.to_int())
      meter.onset(at.to_int(), onset)
    }),
  )
  let ring = Ring(spec.window.onsets_until)
  player.observe_voices(
    Some((offset, onset, slice) => {
      ring.sounding = true
      meter.voice(offset, onset, slice)
    }),
  )
  {
    job: self,
    take: @take.Take(player, Export(spec.window)),
    onsets,
    log,
    meter,
    ring,
    has_effects: false,
  }
}

///|
fn Job::start_cue(self : Job) -> Unit raise RenderFailure {
  let { player, cue, .. } = self.accepted
  guard player.set_gain(LOOP_GAIN) else { abort("the loop gain is in 0..1") }
  cue.start() catch {
    error => raise RenderFailure::Start(error)
  }
}

///|
fn Job::stop(self : Job) -> Unit {
  self.accepted.player.observe_onsets(None)
  self.accepted.player.observe_voices(None)
}

///|
/// Render one block. False once the render is complete.
fn Performance::next_block(self : Performance) -> Bool raise RenderFailure {
  let before = self.take.written()
  let rendered = self.take.next_block() catch {
    error => raise RenderFailure::from_take(error)
  }
  let written = self.take.written()
  if self.log is Some(log) {
    log.end_block()
  }
  self.meter.end_block(written - before)
  if rendered {
    let effects_sound = self.job.accepted.player.effects_sound()
    self.has_effects = self.has_effects || effects_sound
    self.ring.sounding = self.ring.sounding || effects_sound
    self.ring.hear(before, self.job.accepted.player.output())
  }
  rendered && !self.ring.is_over(written)
}

///|
fn Performance::finish(self : Performance) -> Rendering raise RenderFailure {
  let { accepted, spec, } = self.job
  let ring = self.ring
  let cut_ringing = !ring.is_over(self.take.written())
  let frames = ring.audible_until
  let samples = self.take.finish(frames~) catch {
    error => raise RenderFailure::from_take(error)
  }
  let sections = spec.parts.map(run => {
    let { start, end, part, .. } = run
    {
      part: part.name,
      part_id: part.id,
      name: part.section,
      cycles: part.span,
      stats: Stats::analyze(
        samples[start * 2:end * 2],
        onsets=self.onsets.between(start, end),
      ),
    }
  })
  {
    tail_frames: frames - ring.body,
    extent: spec.extent,
    cut_ringing,
    stats: Stats::analyze(samples[:ring.body * 2], onsets=self.onsets.total()),
    whole: Sound(samples, self.log),
    accepted,
    sections: sections[:],
    layers: self.meter.finish()[:],
    has_effects: self.has_effects,
  }
}

///|
fn load_generated(
  store : @moondsp.SampleStore,
  samples : ArrayView[@sound.Sample],
) -> Unit raise RenderFailure {
  @sounds.load_generated(store, offline_rate(), samples~) catch {
    error => raise UnloadableBank(error)
  }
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
/// A sound to write, with the notes that start in it if they were asked for.
pub struct Sound {
  samples : ArrayView[Float]
  peak : Double
  clipped : Int32
  /// A JSON object on each line.
  onsets : String
}

///|
fn Sound::Sound(samples : ArrayView[Float], log : OnsetLog?) -> Sound {
  let (peak, clipped) = for sample in samples; peak = 0.0, clipped = 0 {
    let x = sample.to_double().abs()
    continue peak.max(x), if x > 1.0 { clipped + 1 } else { clipped }
  } nobreak {
    (peak, clipped)
  }
  let onsets = log.map(log => log.rows.to_string()).unwrap_or("")
  { samples, peak, clipped, onsets, }
}

///|
pub fn Sound::frames(self : Sound) -> Int32 {
  self.samples.length() / 2
}
