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
  cycles : @time.Span
  /// Of a range, what was played before it, to have what still sounds in it.
  priv lead : Lead?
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
priv struct Lead {
  frames : Int32
  /// Whether that is all of the score before the range.
  is_all : Bool
  /// The effects that never end, if they are why it is so much.
  endless : Array[String]
}

///|
#derive(@debug.Debug)
pub(all) suberror RenderFailure {
  PastTransport(@time.Rational)
  PastSong(@time.Rational)
  EmptyRange
  MissingSample(@palette.Sample)
  UndecodableSample(@palette.Sample, @flac.FlacError)
  UnusableSample(@palette.Sample, @presets.SampleRefused)
  InvalidRecording(@palette.Sample, String)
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
    PastSong(duration) => "the song has only \{cycles_text(duration)}"
    EmptyRange => "the range is shorter than a sample"
    MissingSample(sample) => "missing sample '\{sample.sound.name()}'"
    UndecodableSample(sample, error) =>
      "cannot decode sample '\{sample.sound.name()}': \{@debug.to_string(error)}"
    InvalidRecording(sample, reason) =>
      "cannot use sample '\{sample.sound.name()}': \{reason}"
    UnusableSample(sample, error) =>
      "cannot use sample '\{sample.sound.name()}': \{error}"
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
/// With a `range`, only that is measured, as it sounds in the whole score.
pub fn Job::Job(
  accepted : @check.AcceptedScore,
  range? : @time.Span,
) -> Job raise RenderFailure {
  let score = accepted.cue.score()
  let rate = @meter.SampleRate(RATE.to_double()) catch {
    _ => abort("invalid offline sample rate: \{RATE} Hz")
  }
  let spec = @plan.RenderSpec(accepted.info, score.tempo, rate, range?) catch {
    @plan.PastTransport(cycle) => raise PastTransport(cycle)
    @plan.TooLong => raise TooLong
    @plan.PastSong(duration) => raise PastSong(duration)
    @plan.EmptyRange => raise EmptyRange
  }
  { accepted, spec, }
}

///|
/// Load the samples the score plays, which every performance shares, and measure
/// them. `read_sample` gives the file of a recording by name.
pub async fn Job::load(
  self : Job,
  read_sample : async (String) -> (Bytes, @sample_assets.ChannelPolicy)?,
) -> Array[(@palette.Sample, Profile)] {
  let { cue, store, .. } = self.accepted
  let loaded = []
  for sample in cue.samples() {
    let pcm = PCM::read(sample, read_sample)
    pcm.register(store, sample)
    loaded.push((sample, pcm.measure()))
  }
  loaded
}

///|
/// Play a song once or a loop for one pass, let the sound ring until it is
/// silent, and measure it, or only measure its range. With `log`, also write down each note.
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
  lead : Lead?
  mut has_effects : Bool
}

///|
/// Call `stop` when done, however it ends.
fn Job::start(self : Job, log~ : Bool) -> Performance raise RenderFailure {
  let { player, info, .. } = self.accepted
  let spec = self.spec
  let onsets = OnsetCounts(cuts(spec))
  let log = if log {
    Some(OnsetLog(info, from=0, until=spec.window.onsets_until))
  } else {
    None
  }
  let meter = Meter(spec)
  let lead = if spec.is_range {
    Some(self.start_before(spec.from))
  } else {
    self.start_cue()
    None
  }
  let frame_of = (at : Int64) => (at - spec.from).to_int()
  player.observe_onsets(
    Some((at, onset) => {
      let at = frame_of(at)
      if log is Some(log) {
        log.record(at, onset)
      }
      onsets.add(at)
      meter.onset(at, onset)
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
    lead,
    has_effects: false,
  }
}

///|
fn Job::start_cue(self : Job, from~ : Int64 = 0L) -> Unit raise RenderFailure {
  let { player, cue, .. } = self.accepted
  guard player.set_gain(LOOP_GAIN) else { abort("the loop gain is in 0..1") }
  cue.start(from~) catch {
    error => raise RenderFailure::Start(error)
  }
}

///|
/// Play up to the frame `until`, from so early that all is heard after it that is heard
/// there of the whole score.
fn Job::start_before(self : Job, until : Int64) -> Lead raise RenderFailure {
  let { player, cue, song, info, .. } = self.accepted
  let starts = info.outline().map(part => self.spec.frame_of(part.span.start))
  let { from, endless, } = cue.lead(song, until, starts=starts[:])
  self.start_cue(from~)
  let rejected = player.rejected_notes()
  for at = from; at < until; {
    let size = (until - at).min(BLOCK.to_int64())
    if player.process(up_to=size.to_int()) is Some(reason) {
      raise Unplayable(reason)
    }
    continue at + size
  }
  let dropped = player.rejected_notes() - rejected
  guard dropped == 0 else { raise RejectedNotes(dropped) }
  { frames: (until - from).to_int(), is_all: from == 0L, endless, }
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
      cycles: run.cycles,
      stats: Stats::analyze(
        samples[start * 2:end * 2],
        onsets=self.onsets.between(start, end),
      ),
    }
  })
  {
    tail_frames: frames - ring.body,
    extent: spec.extent,
    cycles: spec.cycles,
    lead: self.lead,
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
fn offline_rate() -> @moondsp.SampleRate {
  @moondsp.SampleRate(RATE.to_double()) catch {
    error => abort("\{RATE} Hz: \{error}")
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
