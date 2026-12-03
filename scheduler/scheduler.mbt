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
  priv clock : @transport.Playhead
  priv block_frames : @transport.BlockFrames
  /// The longest span one of its blocks can query, at any tempo it accepts.
  priv max_query_window : @pattern.QueryWindow
  priv mut last_error : @transport.TransportError?
  priv contexts : FixedArray[@moondsp.DspContext]
  priv scratch_left : @moondsp.AudioBuffer
  priv scratch_right : @moondsp.AudioBuffer
  priv scratch_send_left : @moondsp.AudioBuffer
  priv scratch_send_right : @moondsp.AudioBuffer
  /// Events whose onset ceil puts at the first sample of the next block.
  priv carried : Array[@playback.PlaybackSourcedEvent]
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
}

///|
///
/// `pools` holds every voice pool this scheduler plays, as they are now, and
/// `route` names the pool that plays a sound. All pools share one clock, one
/// accepted score, and one mix.
pub fn PatternScheduler::PatternScheduler(
  tempo~ : Tempo,
  ctx~ : @moondsp.DspContext,
  pools~ : VoicePools,
  route~ : (@score.Sound) -> PoolId,
) -> PatternScheduler raise @transport.TransportError {
  let owner = pools
  let pools = owner.pools.copy()
  let tempo = tempo.value
  let clock = @transport.Clock::at_start(tempo, ctx.sample_rate().hz()).unwrap_or_error()
  let block_frames = @transport.BlockFrames::new(ctx.block_size()).unwrap_or_error()
  let max_query_window = max_query_window_for(
    sample_rate=ctx.sample_rate().hz(),
    block_size=ctx.block_size(),
  ).unwrap_or_error()
  {
    clock: @transport.Playhead(clock),
    block_frames,
    max_query_window,
    last_error: None,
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
fn PatternScheduler::process_single_event(
  self : PatternScheduler,
  sourced : @playback.PlaybackSourcedEvent,
  whole : @pattern.TimeSpan,
  onset_sample : Int64,
) -> Unit {
  let event = sourced.event()
  // The pool's bindings decide what each key sets and in which unit.
  let controls = NoteOnControls::{
    sound: event.value.sound,
    controls: sourced.controls(),
  }
  let id = (self.route)(event.value.sound)
  guard physical_equal(id.owner, self.owner) && id.index < self.pools.length() else {
    self.rejected_notes += 1
    return
  }
  let instrument = id.index
  let pool = self.pools[instrument]
  guard pool.note_on(controls, self.started) is None else {
    self.rejected_notes += 1
    return
  }
  let started = self.started
  let handle = started.handle()
  let gate = started.gate()
  let endpoint = match gate {
    EventEnd => self.clock.sample_at(whole.end_)
    AfterSeconds =>
      physical_gate_end(
        self.clock,
        whole.begin,
        started.seconds(),
        self.ctx.sample_rate().hz(),
      )
  }
  let end_sample = match endpoint {
    Ok(sample) => sample
    Err(e) => {
      // A note with no end sample cannot be released: it never sounds.
      ignore(pool.kill(handle))
      self.last_error = Some(e)
      return
    }
  }
  let musical_end = if gate is AfterSeconds { None } else { Some(whole.end_) }
  self.active_notes.push_note(
    instrument~,
    handle~,
    origin=sourced.origin(),
    end_sample~,
    musical_end?,
  )
  self.follow_voice(instrument, handle, controls.controls)
  if self.onset_observer is Some(report) &&
    sourced.source() is Some(source) &&
    onset_sample >= 0L {
    report(onset_sample, source)
  }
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
/// Render the block that ends at the clock and starts at `sample_begin`,
/// musical position `num / den`: the events carried into it and, unless
/// playback is idle, its own.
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
) -> Unit {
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
  for sourced in self.carried {
    if sourced.event().whole is Some(whole) {
      self.process_single_event(sourced, whole, sample_begin)
    }
  }
  self.carried.clear()
  let cursor = if self.playback_state.is_idle() {
    sample_begin
  } else {
    let arc = @pattern.TimeSpan(
      @pattern.Rational(num, den),
      self.clock.position(sample_end).unwrap(),
    )
    self.dispatch_events(
      self.playback_state.query_active_sourced_events(arc),
      arc,
      sample_begin,
      sample_end,
      left,
      right,
      send_left,
      send_right,
      write_send,
    )
  }
  ignore(
    self.render_until(
      cursor, sample_end, sample_begin, left, right, send_left, send_right, write_send,
    ),
  )
}

///|
/// Start `events` whose onsets lie in `arc`, rendering up to each, and
/// return the sample rendered to. An onset that ceil puts at `sample_end`
/// is carried into the next block.
fn PatternScheduler::dispatch_events(
  self : PatternScheduler,
  events : Array[@playback.PlaybackSourcedEvent],
  arc : @pattern.TimeSpan,
  sample_begin : Int64,
  sample_end : Int64,
  left : @moondsp.AudioBuffer,
  right : @moondsp.AudioBuffer,
  send_left : @moondsp.AudioBuffer,
  send_right : @moondsp.AudioBuffer,
  write_send : Bool,
) -> Int64 {
  if events.length() > 1 {
    events.sort_by(fn(a, b) {
      @voice_runtime.compare_event_onset(a.event(), b.event())
    })
  }
  let mut cursor = sample_begin
  for sourced in events {
    guard sourced.event().whole is Some(whole) && arc.contains(whole.begin) else {
      continue
    }
    let start = match self.clock.sample_at(whole.begin) {
      Ok(sample) => sample
      Err(e) => {
        self.last_error = Some(e)
        continue
      }
    }
    if start >= sample_end {
      self.carried.push(sourced)
      continue
    }
    if start < cursor {
      continue
    }
    cursor = self.render_until(
      cursor, start, sample_begin, left, right, send_left, send_right, write_send,
    )
    self.process_single_event(sourced, whole, start)
  }
  cursor
}

///|
/// Render one dry stereo block from the current playback snapshot.
/// A queued replacement is accepted at block start before note expiry and
/// event query. Each successful call advances the transport by one block.
/// Buffers must have at least the configured block size and non-overlapping
/// storage; no caller-side clearing is required. If the next transport frame
/// is unrepresentable, both outputs are silenced, the queued snapshot stays
/// staged, and `last_transport_error()` is set.
pub fn PatternScheduler::render_block(
  self : PatternScheduler,
  left : @moondsp.AudioBuffer,
  right : @moondsp.AudioBuffer,
) -> Unit {
  self.render_snapshot_outputs(left, right, left, right, false)
}

///|
/// Render one snapshot block into dry stereo and a post-pan, pre-master-gain
/// stereo send. Output buffers must have at least the configured block size
/// and non-overlapping storage. No caller-side clearing is required.
/// If the next transport frame is unrepresentable, all outputs are silenced,
/// the queued snapshot stays staged, and `last_transport_error()` is set.
pub fn PatternScheduler::render_block_with_send(
  self : PatternScheduler,
  left : @moondsp.AudioBuffer,
  right : @moondsp.AudioBuffer,
  send_left : @moondsp.AudioBuffer,
  send_right : @moondsp.AudioBuffer,
) -> Unit {
  self.render_snapshot_outputs(left, right, send_left, send_right, true)
}

///|
fn PatternScheduler::render_snapshot_outputs(
  self : PatternScheduler,
  left : @moondsp.AudioBuffer,
  right : @moondsp.AudioBuffer,
  send_left : @moondsp.AudioBuffer,
  send_right : @moondsp.AudioBuffer,
  write_send : Bool,
) -> Unit {
  // Clear sends before frame validation so early failure cannot leak old audio.
  if write_send {
    send_left.fill(0.0)
    send_right.fill(0.0)
  }
  let sample_begin = self.clock.sample()
  let num = self.clock.position_num()
  let den = self.clock.position_den()
  if self.clock.advance(self.ctx.block_size().reinterpret_as_uint()) is Some(e) {
    self.last_error = Some(e)
    left.fill(0.0)
    right.fill(0.0)
    self.kill_all_voices()
    self.active_notes.clear()
    return
  }
  self.commit_pending_at(num, den)
  self.active_notes.expire_at_sample(self.pools, sample_begin)
  self.process_block(
    sample_begin, num, den, left, right, send_left, send_right, write_send,
  )
  let size = self.ctx.block_size()
  ignore(@moondsp.sanitize_buffer(left, size))
  ignore(@moondsp.sanitize_buffer(right, size))
  if write_send {
    ignore(@moondsp.sanitize_buffer(send_left, size))
    ignore(@moondsp.sanitize_buffer(send_right, size))
  }
}

///|
/// Convert a note-local physical duration without attaching it to musical tempo.
fn physical_gate_end(
  clock : @transport.Playhead,
  onset : @pattern.Rational,
  seconds : Double,
  sample_rate : Double,
) -> Result[Int64, @transport.TransportError] {
  let start = match clock.sample_at(onset) {
    Ok(sample) => sample
    Err(error) => return Err(error)
  }
  let exact = seconds * sample_rate
  let truncated = exact.to_int64()
  let samples = if truncated.to_double() < exact {
    truncated + 1L
  } else {
    truncated
  }
  if start > 9223372036854775807L - samples {
    return Err(@transport.TransportError::TimeOutOfRange)
  }
  Ok(start + samples)
}
