///|
const RATE : Int32 = @check.RATE

///|
const BLOCK : Int32 = @check.BLOCK

///|
pub using @plan {type Extent}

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
  spec : @plan.RenderSpec
  priv lead : @player.Lead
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
  OutOfBounds(@plan.BoundsError)
  MissingSample(@palette.Sample)
  UndecodableSample(@palette.Sample, @flac.FlacError)
  UnusableSample(@palette.Sample, @presets.SampleRefused)
  InvalidRecording(@palette.Sample, String)
  Start(@player.StartError)
  Unplayable(@player.FaultReason)
  RejectedNotes(Int32)
  TooManyOnsets(Int32)
  InvalidOnset(Int32)
  NothingRepeats
  LoopTooLong
  /// How far the loudest sample is over, in dB.
  AboveFullScale(Double)
  NoNormalizablePeak
  Unencodable(@wav.WavError)
  /// The two versions have neither parts nor a repeat in common.
  SongAndPattern
  /// The older version cannot be played.
  Old(RenderFailure)
  /// Or not at the tempo of the new one.
  OldTempo(@meter.Tempo, @player.FitError)
  /// A range holds these parts of the new version and those of the old.
  OtherParts(String, String)
}

///|
pub impl Show for RenderFailure with fn to_string(self) {
  match self {
    OutOfBounds(PastTransport(cycle)) =>
      "cycle \{cycle} is past the end of the transport"
    OutOfBounds(PastSong(duration)) =>
      "the song has only \{cycles_text(duration)}"
    OutOfBounds(EmptyRange) => "no sample falls into the range"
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
    OutOfBounds(TooLong) =>
      "the render is longer than one array of samples holds"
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
    SongAndPattern =>
      "a song cannot be compared with a pattern: one has parts and the other repeats"
    Old(error) => "in the old version: \{error}"
    OldTempo(tempo, error) =>
      "the old version cannot be played at \{tempo.bpm()} bpm to compare it: \{error}"
    OtherParts(new, old) =>
      "these cycles hold \{new} now and \{old} in the old version: choose cycles that hold the same in both, or leave out --cycles"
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
  Job::planned(accepted, range?)
}

///|
/// With an `extent`, a pattern plays for as long as another.
fn Job::planned(
  accepted : @check.AcceptedScore,
  range? : @time.Span,
  extent? : Extent,
) -> Job raise RenderFailure {
  let score = accepted.cue.score()
  let rate = @meter.SampleRate(RATE.to_double()) catch {
    _ => abort("invalid offline sample rate: \{RATE} Hz")
  }
  let spec = @plan.RenderSpec(accepted.info, score.tempo, rate, range?, extent?) catch {
    error => raise OutOfBounds(error)
  }
  { accepted, spec, }
}

///|
/// Load the samples the score plays, which every performance shares, and measure
/// them. `read_sample` gives the file of a recording by name.
pub async fn Job::load(
  self : Job,
  read_sample : async (String) -> (Bytes, @pcm.ChannelPolicy)?,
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
  let performance = self.start(log~, notes=false)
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
  /// Stereo frames, left and right in turn.
  pcm : FixedArray[Float]
  mut written : Int32
  onsets : OnsetCounts
  log : OnsetLog?
  /// The notes of each layer, kept to compare them.
  notes : LayerNotes?
  meter : Meter
  ring : Ring
  lead : @player.Lead
  mut has_effects : Bool
}

///|
/// Call `stop` when done, however it ends.
fn Job::start(
  self : Job,
  log~ : Bool,
  notes~ : Bool,
) -> Performance raise RenderFailure {
  let { player, info, .. } = self.accepted
  let spec = self.spec
  let onsets = OnsetCounts(cuts(spec))
  let log = if log {
    Some(OnsetLog(info, from=0, until=spec.frames))
  } else {
    None
  }
  let notes = if notes { Some(LayerNotes(spec)) } else { None }
  let meter = Meter(spec, player.gain())
  let lead = self.start_cue()
  let frame_of = (at : Int64) => (at - spec.from).to_int()
  player.observe_onsets(
    Some((at, onset) => {
      let at = frame_of(at)
      if log is Some(log) {
        log.record(at, onset)
      }
      if notes is Some(notes) {
        notes.record(at, onset)
      }
      onsets.add(at)
      meter.onset(at, onset)
    }),
  )
  let ring = Ring(spec.frames)
  player.observe_voices(
    Some((offset, onset, slice) => {
      ring.sounding = true
      meter.voice(offset, onset, slice)
    }),
  )
  {
    job: self,
    pcm: FixedArray::make((spec.frames + spec.longest_ring) * 2, 0.0),
    written: 0,
    onsets,
    log,
    notes,
    meter,
    ring,
    lead,
    has_effects: false,
  }
}

///|
/// Start the score, after what comes before it, as far as that is still heard.
fn Job::start_cue(self : Job) -> @player.Lead raise RenderFailure {
  let { accepted: { player, cue, song, .. }, spec: { from, frames, .. }, } = self
  let lead = cue.start_at(song, from, until=from + frames.to_int64()) catch {
    error => raise RenderFailure::Start(error)
  }
  let refused = player.rejected_notes()
  guard refused == 0 else { raise RejectedNotes(refused) }
  lead
}

///|
fn Job::stop(self : Job) -> Unit {
  self.accepted.player.observe_onsets(None)
  self.accepted.player.observe_voices(None)
}

///|
/// Render one block. False once the render is complete.
fn Performance::next_block(self : Performance) -> Bool raise RenderFailure {
  let { job: { accepted: { player, .. }, spec, }, written: before, .. } = self
  self.meter.begin_block()
  // The score and its ring are measured apart, so no block has both.
  let end = if before < spec.frames {
    spec.frames
  } else {
    spec.frames + spec.longest_ring
  }
  let size = (end - before).min(BLOCK)
  if size > 0 {
    if player.process(up_to=size) is Some(reason) {
      raise Unplayable(reason)
    }
    player.output().interleave(into=self.pcm, at=before)
    self.written += size
  }
  let written = self.written
  if self.log is Some(log) {
    log.end_block()
  }
  if self.notes is Some(notes) {
    notes.end_block()
  }
  self.meter.end_block(size)
  if size > 0 {
    let effects_sound = player.effects_sound()
    self.has_effects = self.has_effects || effects_sound
    self.ring.sounding = self.ring.sounding || effects_sound
    self.ring.hear(before, player.output())
  }
  size > 0 && !self.ring.is_over(written)
}

///|
fn Performance::finish(self : Performance) -> Rendering raise RenderFailure {
  let { accepted, spec, } = self.job
  let ring = self.ring
  let cut_ringing = !ring.is_over(self.written)
  let frames = ring.audible_until
  let refused = accepted.player.rejected_notes()
  guard refused == 0 else { raise RejectedNotes(refused) }
  let samples = self.pcm[:frames * 2]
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
  let layers = self.meter.finish()
  {
    tail_frames: frames - ring.body,
    spec,
    lead: self.lead,
    cut_ringing,
    stats: Stats::analyze(
      samples[:ring.body * 2],
      onsets=self.onsets.total(),
      cuts=self.onsets.cuts,
    ),
    whole: Sound(samples, self.log),
    accepted,
    sections: sections[:],
    // Those of other parts have nothing to do with a range.
    layers: layers.filter(layer => spec.range is None || layer.level is Some(_))[:],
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
