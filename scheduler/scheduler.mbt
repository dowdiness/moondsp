///|
/// What a voice reads at note-on: the event's controls, the pitch of a note
/// or sample as `Note` (ADR-0022), and a sample's number as `SampleNumber`
/// (ADR-0026 Decision 1).
priv struct NoteOnControls {
  sound : @score.Sound
  controls : @pattern.Controls
}

///|
impl @control.ControlSource for NoteOnControls with fn value(self, key) {
  match (key, self.sound) {
    (Note, Note(_, pitch~) | Play(_, pitch~)) =>
      @control.ControlValue::of(pitch)
    (SampleNumber, Play(sample, ..)) =>
      @control.ControlValue::of(sample.number().to_double())
    _ => @control.ControlSource::value(self.controls, key)
  }
}

///|
impl @control.ControlSource for NoteOnControls with fn reader(self, key) {
  @control.ControlSource::reader(self.controls, key)
}

///|
pub struct PatternScheduler {
  priv clock : @transport.Clock
  priv block_frames : @transport.BlockFrames
  /// Where the render path converts an event's endpoint to its sample.
  priv converted : Ref[Int64]
  /// The longest span one of its blocks can query, at any tempo it accepts.
  priv max_query_window : @pattern.QueryWindow
  priv contexts : FixedArray[@moondsp.DspContext]
  priv scratch_left : @moondsp.AudioBuffer
  priv scratch_right : @moondsp.AudioBuffer
  priv scratch_send_left : @moondsp.AudioBuffer
  priv scratch_send_right : @moondsp.AudioBuffer
  priv carried : Array[Onset]
  priv ctx : @moondsp.DspContext
  priv owner : VoicePools
  priv pools : Array[@moondsp.VoicePool]
  priv route : (@score.Sound) -> PoolId
  priv active_notes : @voice_runtime.ActiveNotes
  priv playback_state : @playback.PlaybackState
  priv mut onset_observer : ((
    Int64,
    @pattern.EventWithOrigin[@score.ScoreEvent],
  ) -> Unit)?
  priv mut signal_observer : ((Int64, @identity.SourceAtomId, Double, Double) -> Unit)?
  priv following : FollowingVoices
  /// What the last accepted note started: its voice's handle and its gate.
  priv started : @moondsp.NoteStart
  priv mut rejected_notes : Int32
  priv mut last_sanitized_count : Int32
}

///|
///
/// `pools` holds every voice pool this scheduler plays, as they are now, and
/// `route` names the pool that plays a sound. All pools share one clock, one
/// accepted score, and one mix.
pub fn PatternScheduler::PatternScheduler(
  tempo~ : @transport.Tempo,
  ctx~ : @moondsp.DspContext,
  pools~ : VoicePools,
  route~ : (@score.Sound) -> PoolId,
) -> PatternScheduler raise @transport.TransportError {
  let owner = pools
  let pools = owner.pools.copy()
  let clock = @transport.Clock::at_start(tempo, ctx.sample_rate().hz())
  let block_frames = @transport.BlockFrames(ctx.block_size())
  let max_query_window = max_query_window_for(
    sample_rate=ctx.sample_rate().hz(),
    block_size=ctx.block_size(),
  )
  {
    clock,
    block_frames,
    converted: Ref(0L),
    max_query_window,
    contexts: ctx.shorter_blocks(),
    scratch_left: ctx.make_buffer(),
    scratch_right: ctx.make_buffer(),
    scratch_send_left: ctx.make_buffer(),
    scratch_send_right: ctx.make_buffer(),
    carried: [],
    ctx,
    owner,
    pools,
    route,
    active_notes: @voice_runtime.ActiveNotes(),
    playback_state: @playback.PlaybackState(),
    onset_observer: None,
    signal_observer: None,
    following: FollowingVoices(pools),
    started: @moondsp.NoteStart(),
    rejected_notes: 0,
    last_sanitized_count: 0,
  }
}

///|
/// The longest span one of this scheduler's blocks can query, at any tempo it
/// accepts. Playback admission bounds sources over it.
pub fn PatternScheduler::max_query_window(
  self : PatternScheduler,
) -> @pattern.QueryWindow {
  self.max_query_window
}

///|
priv struct Onset {
  sourced : @playback.PlaybackSourcedEvent
  whole : @pattern.TimeSpan
}

///|
fn PatternScheduler::start_note(
  self : PatternScheduler,
  onset : Onset,
  sample : Int64,
) -> @transport.TransportError? {
  let { sourced, whole, } = onset
  let event = sourced.event()
  // The pool's bindings decide what each key sets and in which unit.
  let controls = NoteOnControls::{
    sound: event.value.sound,
    controls: sourced.controls(),
  }
  let id = (self.route)(event.value.sound)
  guard physical_equal(id.owner, self.owner) && id.index < self.pools.length() else {
    self.rejected_notes += 1
    return None
  }
  let instrument = id.index
  let pool = self.pools[instrument]
  guard pool.note_on(controls, self.started) is None else {
    self.rejected_notes += 1
    return None
  }
  let started = self.started
  let handle = started.handle()
  let gate = started.gate()
  let refused = match gate {
    EventEnd => self.clock.sample_at_into(whole.end_, self.converted)
    AfterSeconds =>
      physical_gate_end(
        self.clock,
        whole.begin,
        started.seconds(),
        self.ctx.sample_rate().hz(),
        self.converted,
      )
  }
  if refused is Some(e) {
    return Some(e)
  }
  let end_sample = self.converted.val
  let musical_end = if gate is AfterSeconds { None } else { Some(whole.end_) }
  self.active_notes.push_note(
    instrument~,
    handle~,
    origin=sourced.origin(),
    end_sample~,
    musical_end?,
  )
  self.follow_voice(instrument, handle, controls.controls)
  if self.onset_observer is Some(report) && sourced.source() is Some(source) {
    report(sample, source)
  }
  None
}

///|
/// Render to an event boundary using preallocated buffers and contexts.
fn PatternScheduler::render_until(
  self : PatternScheduler,
  cursor : Int64,
  stop : Int64,
  sample_begin : Int64,
  left : @moondsp.AudioBuffer,
  right : @moondsp.AudioBuffer,
  send_left : @moondsp.AudioBuffer,
  send_right : @moondsp.AudioBuffer,
  write_send : Bool,
) -> Int64 {
  let mut cursor = cursor
  while cursor < stop {
    self.active_notes.expire_at_sample(self.pools, cursor)
    let next = self.active_notes.next_end_sample(stop)
    let count = (next - cursor).to_int()
    let offset = (cursor - sample_begin).to_int()
    // WHY per-instrument scratch: each pool sanitizes its own output, so one
    // instrument's non-finite sample cannot erase another's contribution.
    for pool in self.pools {
      for i in 0..<count {
        self.scratch_left.set(i, 0.0)
        self.scratch_right.set(i, 0.0)
        if write_send {
          self.scratch_send_left.set(i, 0.0)
          self.scratch_send_right.set(i, 0.0)
        }
      }
      if write_send {
        pool.process_with_send(
          self.contexts[count],
          self.scratch_left,
          self.scratch_right,
          self.scratch_send_left,
          self.scratch_send_right,
        )
      } else {
        pool.process(
          self.contexts[count],
          self.scratch_left,
          self.scratch_right,
        )
      }
      self.last_sanitized_count += pool.last_sanitized_count()
      for i in 0..<count {
        left.set(offset + i, left.get(offset + i) + self.scratch_left.get(i))
        right.set(offset + i, right.get(offset + i) + self.scratch_right.get(i))
        if write_send {
          send_left.set(
            offset + i,
            send_left.get(offset + i) + self.scratch_send_left.get(i),
          )
          send_right.set(
            offset + i,
            send_right.get(offset + i) + self.scratch_send_right.get(i),
          )
        }
      }
    }
    cursor = next
  }
  self.active_notes.expire_at_sample(self.pools, cursor)
  cursor
}

///|
fn PatternScheduler::process_block(
  self : PatternScheduler,
  sample_begin : Int64,
  num : Int64,
  den : Int64,
  left : @moondsp.AudioBuffer,
  right : @moondsp.AudioBuffer,
  send_left : @moondsp.AudioBuffer,
  send_right : @moondsp.AudioBuffer,
  write_send : Bool,
) -> @transport.TransportError? {
  let sounding = self.playback_state.sounding_at(num, den)
  self.active_notes.expire_at_sample(self.pools, sample_begin)
  let sample_end = self.clock.sample()
  left.fill(0.0)
  right.fill(0.0)
  if write_send {
    send_left.fill(0.0)
    send_right.fill(0.0)
  }
  // Voices started earlier follow their buses from this block's start; a
  // voice starting inside the block begins from its own onset value.
  for pool in self.pools {
    pool.update_follows(num, den)
  }
  self.observe_followed(num, den, sample_begin)
  for onset in self.carried {
    if self.start_note(onset, sample_begin) is Some(e) {
      return Some(e)
    }
  }
  self.carried.clear()
  let mut cursor = sample_begin
  if sounding is Some(run) {
    let arc = @pattern.TimeSpan(@pattern.Rational(num, den), self.clock.now())
    let events = run.query(arc)
    if events.length() > 1 {
      events.sort_by(fn(a, b) {
        @voice_runtime.compare_event_onset(a.event(), b.event())
      })
    }
    for sourced in events {
      guard sourced.event().whole is Some(whole) && arc.contains(whole.begin) else {
        continue
      }
      let onset = { sourced, whole, }
      if self.clock.sample_at_into(whole.begin, self.converted) is Some(e) {
        return Some(e)
      }
      let start = self.converted.val
      if start == sample_end {
        self.carried.push(onset)
        continue
      }
      cursor = self.render_until(
        cursor, start, sample_begin, left, right, send_left, send_right, write_send,
      )
      if self.start_note(onset, start) is Some(e) {
        return Some(e)
      }
    }
  }
  ignore(
    self.render_until(
      cursor, sample_end, sample_begin, left, right, send_left, send_right, write_send,
    ),
  )
  None
}

///|
/// Render one dry stereo block from the current playback snapshot into
/// buffers of at least the block size with non-overlapping storage.
pub fn PatternScheduler::render_block(
  self : PatternScheduler,
  left : @moondsp.AudioBuffer,
  right : @moondsp.AudioBuffer,
) -> @transport.TransportError? {
  self.render_snapshot_outputs(left, right, left, right, false)
}

///|
/// `render_block`, also writing the post-pan, pre-master-gain stereo send.
pub fn PatternScheduler::render_block_with_send(
  self : PatternScheduler,
  left : @moondsp.AudioBuffer,
  right : @moondsp.AudioBuffer,
  send_left : @moondsp.AudioBuffer,
  send_right : @moondsp.AudioBuffer,
) -> @transport.TransportError? {
  self.render_snapshot_outputs(left, right, send_left, send_right, true)
}

///|
/// Number of non-finite samples replaced with 0.0 during the most recent
/// render_block() call anywhere in the output it hands out: by itself and by
/// what it rendered. Returns 0 if output was clean.
pub fn PatternScheduler::last_sanitized_count(self : PatternScheduler) -> Int32 {
  self.last_sanitized_count
}

///|
fn PatternScheduler::render_snapshot_outputs(
  self : PatternScheduler,
  left : @moondsp.AudioBuffer,
  right : @moondsp.AudioBuffer,
  send_left : @moondsp.AudioBuffer,
  send_right : @moondsp.AudioBuffer,
  write_send : Bool,
) -> @transport.TransportError? {
  let sample_begin = self.clock.sample()
  self.last_sanitized_count = 0
  let num = self.clock.position_num()
  let den = self.clock.position_den()
  let failed = match
    self.clock.advance(self.ctx.block_size().reinterpret_as_uint()) {
    Some(e) => Some(e)
    None =>
      self.process_block(
        sample_begin, num, den, left, right, send_left, send_right, write_send,
      )
  }
  let size = self.ctx.block_size()
  if failed is Some(_) {
    left.fill(0.0)
    right.fill(0.0)
    if write_send {
      send_left.fill(0.0)
      send_right.fill(0.0)
    }
    self.kill_all_voices()
    self.active_notes.clear()
    self.carried.clear()
    self.last_sanitized_count = 0
  } else {
    self.last_sanitized_count += @moondsp.sanitize_buffer(left, size) +
      @moondsp.sanitize_buffer(right, size)
    if write_send {
      self.last_sanitized_count += @moondsp.sanitize_buffer(send_left, size) +
        @moondsp.sanitize_buffer(send_right, size)
    }
  }
  failed
}

///|
/// Convert a note-local physical duration without attaching it to musical
/// tempo, writing the sample it ends at into `output`.
fn physical_gate_end(
  clock : @transport.Clock,
  onset : @pattern.Rational,
  seconds : Double,
  sample_rate : Double,
  output : Ref[Int64],
) -> @transport.TransportError? {
  if clock.sample_at_into(onset, output) is Some(error) {
    return Some(error)
  }
  let start = output.val
  let exact = seconds * sample_rate
  let truncated = exact.to_int64()
  let samples = if truncated.to_double() < exact {
    truncated + 1L
  } else {
    truncated
  }
  if start > 9223372036854775807L - samples {
    return Some(@transport.TransportError::TimeOutOfRange)
  }
  output.val = start + samples
  None
}
