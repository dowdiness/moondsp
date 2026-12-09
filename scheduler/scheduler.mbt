///|
/// What a voice reads at note-on: the event's controls, the pitch of a note
/// or sample as `Note` (ADR-0022), and a sample's number as `SampleNumber`
/// (ADR-0026 Decision 1).
priv struct NoteOnControls {
  mut sound : @score.Sound?
  mut controls : @pattern.Controls
}

///|
impl @control.ControlSource for NoteOnControls with fn value(self, key) {
  match (key, self.sound) {
    (Note, Some(Note(_, pitch~) | Play(_, pitch~))) =>
      @control.ControlValue::of(pitch)
    (SampleNumber, Some(Play(sample, ..))) =>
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
  priv sample_rate : @transport.SampleRate
  priv block_frames : @transport.BlockFrames
  /// The longest span one of its blocks can query, at any tempo it accepts.
  priv max_query_window : @pattern.QueryWindow
  priv contexts : FixedArray[@moondsp.DspContext]
  priv scratch_left : @moondsp.AudioBuffer
  priv scratch_right : @moondsp.AudioBuffer
  priv scratch_send_left : @moondsp.AudioBuffer
  priv scratch_send_right : @moondsp.AudioBuffer
  priv scratch_delay_send_left : @moondsp.AudioBuffer
  priv scratch_delay_send_right : @moondsp.AudioBuffer
  priv carried_sourced : Array[@playback.PlaybackSourcedEvent]
  priv carried_whole : Array[@pattern.TimeSpan]
  priv query_events : Array[@playback.PlaybackSourcedEvent]
  priv note_on_controls : NoteOnControls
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
  priv mut has_delay_time : Bool
  priv mut delay_time_cycles_val : Double
  priv mut has_delay_feedback : Bool
  priv mut delay_feedback_val : Double
  priv mut block_start_has_delay_time : Bool
  priv mut block_start_delay_time_val : Double
  priv mut block_start_has_delay_feedback : Bool
  priv mut block_start_delay_feedback_val : Double
  priv delay_change_offsets : Array[Int32]
  priv delay_change_has_time : Array[Bool]
  priv delay_change_time : Array[Double]
  priv delay_change_has_feedback : Array[Bool]
  priv delay_change_feedback : Array[Double]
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
) -> PatternScheduler raise UnsupportedFormat {
  let owner = pools
  let pools = owner.pools.copy()
  let sample_rate = @transport.SampleRate(ctx.sample_rate().hz()) catch {
    _ => raise UnsupportedSampleRate
  }
  let block_frames = @transport.BlockFrames(ctx.block_size()) catch {
    _ => raise UnsupportedBlockSize
  }
  let clock = @transport.Clock::at_start(tempo, sample_rate)
  let max_query_window = max_query_window_for(sample_rate~, frames=block_frames)
  {
    clock,
    sample_rate,
    block_frames,
    max_query_window,
    contexts: ctx.shorter_blocks(),
    scratch_left: ctx.make_buffer(),
    scratch_right: ctx.make_buffer(),
    scratch_send_left: ctx.make_buffer(),
    scratch_send_right: ctx.make_buffer(),
    scratch_delay_send_left: ctx.make_buffer(),
    scratch_delay_send_right: ctx.make_buffer(),
    carried_sourced: [],
    carried_whole: [],
    query_events: [],
    note_on_controls: {
      sound: None,
      controls: @pattern.Controls::fixed(@pattern.ControlMap::empty()),
    },
    ctx,
    owner,
    pools,
    route,
    active_notes: @voice_runtime.ActiveNotes(),
    playback_state: @playback.PlaybackState(grid=clock.grid()),
    onset_observer: None,
    signal_observer: None,
    following: FollowingVoices(pools),
    started: @moondsp.NoteStart(),
    has_delay_time: false,
    delay_time_cycles_val: 0.0,
    has_delay_feedback: false,
    delay_feedback_val: 0.0,
    block_start_has_delay_time: false,
    block_start_delay_time_val: 0.0,
    block_start_has_delay_feedback: false,
    block_start_delay_feedback_val: 0.0,
    delay_change_offsets: Array(capacity=64),
    delay_change_has_time: Array(capacity=64),
    delay_change_time: Array(capacity=64),
    delay_change_has_feedback: Array(capacity=64),
    delay_change_feedback: Array(capacity=64),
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
/// Stable, allocation-free in-place insertion sort by onset time.
fn sort_events_by_onset(events : Array[@playback.PlaybackSourcedEvent]) -> Unit {
  for i in 1..<events.length() {
    let key = events[i]
    let mut j = i - 1
    while j >= 0 &&
          @voice_runtime.compare_event_onset(events[j].event(), key.event()) > 0 {
      events[j + 1] = events[j]
      j -= 1
    }
    events[j + 1] = key
  }
}

///|
fn PatternScheduler::record_delay_change(
  self : PatternScheduler,
  offset : Int32,
  has_time : Bool,
  time_val : Double,
  has_feedback : Bool,
  feedback_val : Double,
) -> Unit {
  if !has_time && !has_feedback {
    return
  }
  let n = self.delay_change_offsets.length()
  if n > 0 && self.delay_change_offsets[n - 1] == offset {
    if has_time {
      self.delay_change_has_time[n - 1] = true
      self.delay_change_time[n - 1] = time_val
    }
    if has_feedback {
      self.delay_change_has_feedback[n - 1] = true
      self.delay_change_feedback[n - 1] = feedback_val
    }
  } else {
    self.delay_change_offsets.push(offset)
    self.delay_change_has_time.push(has_time)
    self.delay_change_time.push(time_val)
    self.delay_change_has_feedback.push(has_feedback)
    self.delay_change_feedback.push(feedback_val)
  }
}

///|
/// Closed span-gating policy for a note that will sound.
/// `Skip` is excluded by construction so downstream release resolution
/// handles only playable notes.
priv enum SpanGate {
  Full
  Scaled(@voice_runtime.OpenUnitRatio)
}

///|
/// Closed note-release policy parsed once from `GateRatio` and `Hold` at
/// note-on.
priv enum GatePolicy {
  Skip
  Play(SpanGate)
}

///|
/// Parse `GateRatio` and `Hold` once at the note-on boundary.
/// Returns `None` when `GateRatio` is present with an out-of-range value.
fn parse_gate_policy(controls : @pattern.Controls) -> GatePolicy? {
  let gate_ratio_val = @control.ControlSource::value(controls, GateRatio)
  if gate_ratio_val.is_absent() {
    return Some(Play(Full))
  }
  let ratio = gate_ratio_val.unwrap_or(1.0)
  if ratio == 0.0 {
    if @control.ControlSource::value(controls, Hold).is_absent() {
      Some(Skip)
    } else {
      Some(Play(Full))
    }
  } else if ratio == 1.0 {
    Some(Play(Full))
  } else {
    match @voice_runtime.OpenUnitRatio::from_double(ratio) {
      Some(open) => Some(Play(Scaled(open)))
      None => None
    }
  }
}

///|
/// Pure release decision and end-sample calculation for a started note.
/// Returns `None` when the clock cannot represent the note's onset or release
/// sample.
fn resolve_note_release(
  gate : @moondsp.NoteGate,
  hold_seconds : Double,
  whole : @pattern.TimeSpan,
  span_gate : SpanGate,
  sample_rate_hz : Double,
  clock : @transport.Clock,
) -> @voice_runtime.NoteRelease? {
  match gate {
    EventEnd => {
      guard @transport.reachable(whole.end_) is Some(end_) else { return None }
      let raw_end = clock.sample_at(end_)
      match span_gate {
        Scaled(ratio) => {
          guard @transport.reachable(whole.begin) is Some(begin) else {
            return None
          }
          let end_sample = @voice_runtime.scaled_gate_end(
            clock.sample_at(begin),
            raw_end,
            ratio,
          )
          Some(
            @voice_runtime.NoteRelease::scaled(end_sample, begin, end_, ratio),
          )
        }
        Full => Some(@voice_runtime.NoteRelease::musical(raw_end, end_))
      }
    }
    AfterSeconds => {
      guard @transport.reachable(whole.begin) is Some(begin) else {
        return None
      }
      let start = clock.sample_at(begin)
      let samples = physical_samples(hold_seconds, sample_rate_hz)
      guard start <= 9223372036854775807L - samples else { return None }
      Some(@voice_runtime.NoteRelease::fixed(start + samples))
    }
  }
}

///|
fn PatternScheduler::start_note(
  self : PatternScheduler,
  sourced : @playback.PlaybackSourcedEvent,
  whole : @pattern.TimeSpan,
  sample : Int64,
  sample_begin : Int64,
) -> @transport.ClockExhausted? {
  let event = sourced.event()
  // The pool's bindings decide what each key sets and in which unit.
  let controls = self.note_on_controls
  controls.sound = Some(event.value.sound)
  controls.controls = sourced.controls()
  let id = (self.route)(event.value.sound)
  guard physical_equal(id.owner, self.owner) && id.index < self.pools.length() else {
    self.rejected_notes += 1
    return None
  }
  let span_gate = match parse_gate_policy(controls.controls) {
    Some(Skip) => return None
    Some(Play(span_gate)) => span_gate
    None => {
      self.rejected_notes += 1
      return None
    }
  }
  let instrument = id.index
  let pool = self.pools[instrument]
  guard pool.note_on(controls, self.started) is None else {
    self.rejected_notes += 1
    return None
  }
  let delay_time = @control.ControlSource::value(
    controls.controls,
    @control.Control::DelayTime,
  )
  let has_time = !delay_time.is_absent()
  let time_val = delay_time.unwrap_or(0.0)
  if has_time {
    self.has_delay_time = true
    self.delay_time_cycles_val = time_val
  }
  let delay_fb = @control.ControlSource::value(
    controls.controls,
    @control.Control::DelayFeedback,
  )
  let has_fb = !delay_fb.is_absent()
  let fb_val = delay_fb.unwrap_or(0.0)
  if has_fb {
    self.has_delay_feedback = true
    self.delay_feedback_val = fb_val
  }
  if has_time || has_fb {
    self.record_delay_change(
      (sample - sample_begin).to_int(),
      has_time,
      time_val,
      has_fb,
      fb_val,
    )
  }
  let started = self.started
  let handle = started.handle()
  let origin = sourced.origin()
  guard resolve_note_release(
      started.gate(),
      started.seconds(),
      whole,
      span_gate,
      self.ctx.sample_rate().hz(),
      self.clock,
    )
    is Some(release) else {
    return Some(@transport.ClockExhausted)
  }
  self.active_notes.push_note(instrument~, handle~, origin~, release~)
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
  delay_send_left : @moondsp.AudioBuffer,
  delay_send_right : @moondsp.AudioBuffer,
  write_delay_send : Bool,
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
        if write_delay_send {
          self.scratch_delay_send_left.set(i, 0.0)
          self.scratch_delay_send_right.set(i, 0.0)
        }
      }
      if write_send && write_delay_send {
        pool.process_with_sends(
          self.contexts[count],
          self.scratch_left,
          self.scratch_right,
          self.scratch_send_left,
          self.scratch_send_right,
          self.scratch_delay_send_left,
          self.scratch_delay_send_right,
        )
      } else if write_send {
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
        if write_delay_send {
          delay_send_left.set(
            offset + i,
            delay_send_left.get(offset + i) +
            self.scratch_delay_send_left.get(i),
          )
          delay_send_right.set(
            offset + i,
            delay_send_right.get(offset + i) +
            self.scratch_delay_send_right.get(i),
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
  delay_send_left : @moondsp.AudioBuffer,
  delay_send_right : @moondsp.AudioBuffer,
  write_delay_send : Bool,
) -> @transport.ClockExhausted? {
  self.block_start_has_delay_time = self.has_delay_time
  self.block_start_delay_time_val = self.delay_time_cycles_val
  self.block_start_has_delay_feedback = self.has_delay_feedback
  self.block_start_delay_feedback_val = self.delay_feedback_val
  self.delay_change_offsets.clear()
  self.delay_change_has_time.clear()
  self.delay_change_time.clear()
  self.delay_change_has_feedback.clear()
  self.delay_change_feedback.clear()
  let sounding = self.playback_state.sounding_at(num, den)
  self.active_notes.expire_at_sample(self.pools, sample_begin)
  let sample_end = self.clock.sample()
  left.fill(0.0)
  right.fill(0.0)
  if write_send {
    send_left.fill(0.0)
    send_right.fill(0.0)
  }
  if write_delay_send {
    delay_send_left.fill(0.0)
    delay_send_right.fill(0.0)
  }
  // Voices started earlier follow their buses from this block's start; a
  // voice starting inside the block begins from its own onset value.
  for pool in self.pools {
    pool.update_follows(num, den)
  }
  self.observe_followed(num, den, sample_begin)
  for i in 0..<self.carried_sourced.length() {
    if self.start_note(
        self.carried_sourced[i],
        self.carried_whole[i],
        sample_begin,
        sample_begin,
      )
      is Some(e) {
      return Some(e)
    }
  }
  self.carried_sourced.clear()
  self.carried_whole.clear()
  let mut cursor = sample_begin
  if sounding is Some(run) {
    let end_num = self.clock.position_num()
    let end_den = self.clock.position_den()
    self.query_events.clear()
    run.query_onsets_into(num, den, end_num, end_den, self.query_events)
    if self.query_events.length() > 1 {
      sort_events_by_onset(self.query_events)
    }
    for sourced in self.query_events {
      guard sourced.event().whole is Some(whole) &&
        whole.begin.compare_fraction(num, den) >= 0 &&
        whole.begin.compare_fraction(end_num, end_den) < 0 else {
        continue
      }
      guard @transport.reachable(whole.begin) is Some(begin) else {
        return Some(@transport.ClockExhausted)
      }
      let start = self.clock.sample_at(begin)
      if start == sample_end {
        self.carried_sourced.push(sourced)
        self.carried_whole.push(whole)
        continue
      }
      cursor = self.render_until(
        cursor, start, sample_begin, left, right, send_left, send_right, write_send,
        delay_send_left, delay_send_right, write_delay_send,
      )
      if self.start_note(sourced, whole, start, sample_begin) is Some(e) {
        return Some(e)
      }
    }
    self.query_events.clear()
  }
  ignore(
    self.render_until(
      cursor, sample_end, sample_begin, left, right, send_left, send_right, write_send,
      delay_send_left, delay_send_right, write_delay_send,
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
) -> @transport.ClockExhausted? {
  self.render_snapshot_outputs(
    left, right, left, right, false, left, right, false,
  )
}

///|
/// `render_block`, also writing the post-pan, pre-master-gain stereo send.
pub fn PatternScheduler::render_block_with_send(
  self : PatternScheduler,
  left : @moondsp.AudioBuffer,
  right : @moondsp.AudioBuffer,
  send_left : @moondsp.AudioBuffer,
  send_right : @moondsp.AudioBuffer,
) -> @transport.ClockExhausted? {
  self.render_snapshot_outputs(
    left, right, send_left, send_right, true, left, right, false,
  )
}

///|
/// `render_block`, also writing both the reverb stereo send and the delay stereo send.
pub fn PatternScheduler::render_block_with_sends(
  self : PatternScheduler,
  left : @moondsp.AudioBuffer,
  right : @moondsp.AudioBuffer,
  send_left : @moondsp.AudioBuffer,
  send_right : @moondsp.AudioBuffer,
  delay_send_left : @moondsp.AudioBuffer,
  delay_send_right : @moondsp.AudioBuffer,
) -> @transport.ClockExhausted? {
  self.render_snapshot_outputs(
    left, right, send_left, send_right, true, delay_send_left, delay_send_right,
    true,
  )
}

///|
/// Last shared delay time in cycles seen on note onset, or `None` before any.
pub fn PatternScheduler::delay_time_cycles(self : PatternScheduler) -> Double? {
  if self.has_delay_time {
    Some(self.delay_time_cycles_val)
  } else {
    None
  }
}

///|
/// Last shared delay feedback seen on note onset, or `None` before any.
pub fn PatternScheduler::delay_feedback(self : PatternScheduler) -> Double? {
  if self.has_delay_feedback {
    Some(self.delay_feedback_val)
  } else {
    None
  }
}

///|
/// Allocation-free read of `delay_time_cycles`, falling back to `default`.
pub fn PatternScheduler::delay_time_cycles_or(
  self : PatternScheduler,
  default : Double,
) -> Double {
  if self.has_delay_time {
    self.delay_time_cycles_val
  } else {
    default
  }
}

///|
/// Allocation-free read of `delay_feedback`, falling back to `default`.
pub fn PatternScheduler::delay_feedback_or(
  self : PatternScheduler,
  default : Double,
) -> Double {
  if self.has_delay_feedback {
    self.delay_feedback_val
  } else {
    default
  }
}

///|
/// Clear shared delay time and feedback overrides back to unset.

///|
/// Allocation-free read of `delay_time_cycles` at the start of the most recent
/// rendered block (before any note-on inside that block), falling back to `default`.
pub fn PatternScheduler::block_start_delay_time_cycles_or(
  self : PatternScheduler,
  default : Double,
) -> Double {
  if self.block_start_has_delay_time {
    self.block_start_delay_time_val
  } else {
    default
  }
}

///|
/// Allocation-free read of `delay_feedback` at the start of the most recent
/// rendered block (before any note-on inside that block), falling back to `default`.
pub fn PatternScheduler::block_start_delay_feedback_or(
  self : PatternScheduler,
  default : Double,
) -> Double {
  if self.block_start_has_delay_feedback {
    self.block_start_delay_feedback_val
  } else {
    default
  }
}

///|
/// Number of distinct sample offsets within the most recent rendered block at
/// which note onsets changed shared delay parameters.
pub fn PatternScheduler::delay_change_count(self : PatternScheduler) -> Int32 {
  self.delay_change_offsets.length()
}

///|
/// Sample offset (within the most recent rendered block) of delay change `index`.
pub fn PatternScheduler::delay_change_offset(
  self : PatternScheduler,
  index : Int32,
) -> Int32 {
  self.delay_change_offsets[index]
}

///|
/// Whether delay change `index` updated `delay_time_cycles`.
pub fn PatternScheduler::delay_change_has_time(
  self : PatternScheduler,
  index : Int32,
) -> Bool {
  self.delay_change_has_time[index]
}

///|
/// Delay time in cycles for delay change `index`.
pub fn PatternScheduler::delay_change_time_cycles(
  self : PatternScheduler,
  index : Int32,
) -> Double {
  self.delay_change_time[index]
}

///|
/// Whether delay change `index` updated `delay_feedback`.
pub fn PatternScheduler::delay_change_has_feedback(
  self : PatternScheduler,
  index : Int32,
) -> Bool {
  self.delay_change_has_feedback[index]
}

///|
/// Delay feedback amount for delay change `index`.
pub fn PatternScheduler::delay_change_feedback(
  self : PatternScheduler,
  index : Int32,
) -> Double {
  self.delay_change_feedback[index]
}

///|
/// Clear shared delay time and feedback overrides back to unset.
pub fn PatternScheduler::reset_delay_params(self : PatternScheduler) -> Unit {
  self.has_delay_time = false
  self.delay_time_cycles_val = 0.0
  self.has_delay_feedback = false
  self.delay_feedback_val = 0.0
  self.block_start_has_delay_time = false
  self.block_start_delay_time_val = 0.0
  self.block_start_has_delay_feedback = false
  self.block_start_delay_feedback_val = 0.0
  self.delay_change_offsets.clear()
  self.delay_change_has_time.clear()
  self.delay_change_time.clear()
  self.delay_change_has_feedback.clear()
  self.delay_change_feedback.clear()
}

///|
/// Number of non-finite samples replaced with 0.0 during the most recent
/// render_block() call anywhere in the output it hands out: by itself and by
/// what it rendered. Returns 0 if output was clean.
pub fn PatternScheduler::last_sanitized_count(self : PatternScheduler) -> Int32 {
  self.last_sanitized_count
}

///|
fn PatternScheduler::render_pools_only(
  self : PatternScheduler,
  left : @moondsp.AudioBuffer,
  right : @moondsp.AudioBuffer,
  send_left : @moondsp.AudioBuffer,
  send_right : @moondsp.AudioBuffer,
  write_send : Bool,
  delay_send_left : @moondsp.AudioBuffer,
  delay_send_right : @moondsp.AudioBuffer,
  write_delay_send : Bool,
) -> Unit {
  let count = self.ctx.block_size()
  left.fill(0.0)
  right.fill(0.0)
  if write_send {
    send_left.fill(0.0)
    send_right.fill(0.0)
  }
  if write_delay_send {
    delay_send_left.fill(0.0)
    delay_send_right.fill(0.0)
  }
  for pool in self.pools {
    for i in 0..<count {
      self.scratch_left.set(i, 0.0)
      self.scratch_right.set(i, 0.0)
      if write_send {
        self.scratch_send_left.set(i, 0.0)
        self.scratch_send_right.set(i, 0.0)
      }
      if write_delay_send {
        self.scratch_delay_send_left.set(i, 0.0)
        self.scratch_delay_send_right.set(i, 0.0)
      }
    }
    if write_send && write_delay_send {
      pool.process_with_sends(
        self.contexts[count],
        self.scratch_left,
        self.scratch_right,
        self.scratch_send_left,
        self.scratch_send_right,
        self.scratch_delay_send_left,
        self.scratch_delay_send_right,
      )
    } else if write_send {
      pool.process_with_send(
        self.contexts[count],
        self.scratch_left,
        self.scratch_right,
        self.scratch_send_left,
        self.scratch_send_right,
      )
    } else {
      pool.process(self.contexts[count], self.scratch_left, self.scratch_right)
    }
    self.last_sanitized_count += pool.last_sanitized_count()
    for i in 0..<count {
      left.set(i, left.get(i) + self.scratch_left.get(i))
      right.set(i, right.get(i) + self.scratch_right.get(i))
      if write_send {
        send_left.set(i, send_left.get(i) + self.scratch_send_left.get(i))
        send_right.set(i, send_right.get(i) + self.scratch_send_right.get(i))
      }
      if write_delay_send {
        delay_send_left.set(
          i,
          delay_send_left.get(i) + self.scratch_delay_send_left.get(i),
        )
        delay_send_right.set(
          i,
          delay_send_right.get(i) + self.scratch_delay_send_right.get(i),
        )
      }
    }
  }
  self.last_sanitized_count += @moondsp.sanitize_buffer(left, count) +
    @moondsp.sanitize_buffer(right, count)
  if write_send {
    self.last_sanitized_count += @moondsp.sanitize_buffer(send_left, count) +
      @moondsp.sanitize_buffer(send_right, count)
  }
  if write_delay_send {
    self.last_sanitized_count += @moondsp.sanitize_buffer(
        delay_send_left, count,
      ) +
      @moondsp.sanitize_buffer(delay_send_right, count)
  }
}

///|
fn PatternScheduler::render_snapshot_outputs(
  self : PatternScheduler,
  left : @moondsp.AudioBuffer,
  right : @moondsp.AudioBuffer,
  send_left : @moondsp.AudioBuffer,
  send_right : @moondsp.AudioBuffer,
  write_send : Bool,
  delay_send_left : @moondsp.AudioBuffer,
  delay_send_right : @moondsp.AudioBuffer,
  write_delay_send : Bool,
) -> @transport.ClockExhausted? {
  self.last_sanitized_count = 0
  // Stop advancing the musical clock once a finite song has reached its end
  // and all active notes have finished gating off; only pool releases remain.
  if self.active_notes.length() == 0 &&
    self.carried_sourced.is_empty() &&
    self.playback_state.is_finite_song_finished(self.clock) {
    self.render_pools_only(
      left, right, send_left, send_right, write_send, delay_send_left, delay_send_right,
      write_delay_send,
    )
    return None
  }
  let sample_begin = self.clock.sample()
  let num = self.clock.position_num()
  let den = self.clock.position_den()
  let failed = match
    self.clock.advance(self.ctx.block_size().reinterpret_as_uint()) {
    Some(e) => Some(e)
    None =>
      self.process_block(
        sample_begin, num, den, left, right, send_left, send_right, write_send, delay_send_left,
        delay_send_right, write_delay_send,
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
    if write_delay_send {
      delay_send_left.fill(0.0)
      delay_send_right.fill(0.0)
    }
    self.kill_all_voices()
    self.active_notes.clear()
    self.carried_sourced.clear()
    self.carried_whole.clear()
    self.query_events.clear()
    self.last_sanitized_count = 0
  } else {
    self.last_sanitized_count += @moondsp.sanitize_buffer(left, size) +
      @moondsp.sanitize_buffer(right, size)
    if write_send {
      self.last_sanitized_count += @moondsp.sanitize_buffer(send_left, size) +
        @moondsp.sanitize_buffer(send_right, size)
    }
    if write_delay_send {
      self.last_sanitized_count += @moondsp.sanitize_buffer(
          delay_send_left, size,
        ) +
        @moondsp.sanitize_buffer(delay_send_right, size)
    }
  }
  failed
}

///|
fn physical_samples(seconds : Double, sample_rate : Double) -> Int64 {
  let exact = seconds * sample_rate
  let truncated = exact.to_int64()
  if truncated.to_double() < exact {
    truncated + 1L
  } else {
    truncated
  }
}
