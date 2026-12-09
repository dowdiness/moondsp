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
/// Sample-accurate shared delay parameter update recorded at a note onset
/// within the most recently rendered block.
pub struct DelayChange {
  priv mut sample_offset : Int32
  priv mut time_cycles : @control.ControlValue
  priv mut feedback : @control.ControlValue
}

///|
fn DelayChange::empty() -> DelayChange {
  {
    sample_offset: 0,
    time_cycles: @control.ControlValue::absent(),
    feedback: @control.ControlValue::absent(),
  }
}

///|
/// Sample offset within the most recently rendered block.
pub fn DelayChange::sample_offset(self : DelayChange) -> Int32 {
  self.sample_offset
}

///|
/// Updated shared delay time in cycles, or absent when unchanged. Allocates nothing.
pub fn DelayChange::time_cycles(self : DelayChange) -> @control.ControlValue {
  self.time_cycles
}

///|
/// Updated shared delay feedback amount, or absent when unchanged. Allocates nothing.
pub fn DelayChange::feedback(self : DelayChange) -> @control.ControlValue {
  self.feedback
}

///|
pub struct PatternScheduler {
  priv clock : @transport.Clock
  priv sample_rate : @transport.SampleRate
  priv block_frames : @transport.BlockFrames
  /// The longest span one of its blocks can query, at any tempo it accepts.
  priv max_query_window : @pattern.QueryWindow
  priv contexts : FixedArray[@moondsp.DspContext]
  priv scratch_output : @moondsp.StereoBuffer
  priv scratch_reverb_send : @moondsp.StereoBuffer
  priv scratch_delay_send : @moondsp.StereoBuffer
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
  priv mut delay_time_cycles : @control.ControlValue
  priv mut delay_feedback : @control.ControlValue
  priv mut block_start_delay_time : @control.ControlValue
  priv mut block_start_delay_feedback : @control.ControlValue
  priv delay_changes : Array[DelayChange]
  priv mut delay_change_count : Int32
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
    scratch_output: ctx.make_stereo_buffer(),
    scratch_reverb_send: ctx.make_stereo_buffer(),
    scratch_delay_send: ctx.make_stereo_buffer(),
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
    delay_time_cycles: @control.ControlValue::absent(),
    delay_feedback: @control.ControlValue::absent(),
    block_start_delay_time: @control.ControlValue::absent(),
    block_start_delay_feedback: @control.ControlValue::absent(),
    delay_changes: Array::makei(64, _ => DelayChange::empty()),
    delay_change_count: 0,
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
  time_cycles : @control.ControlValue,
  feedback : @control.ControlValue,
) -> Unit {
  if time_cycles.is_absent() && feedback.is_absent() {
    return
  }
  let n = self.delay_change_count
  if n > 0 && self.delay_changes[n - 1].sample_offset == offset {
    let existing = self.delay_changes[n - 1]
    if !time_cycles.is_absent() {
      existing.time_cycles = time_cycles
    }
    if !feedback.is_absent() {
      existing.feedback = feedback
    }
  } else {
    if n < self.delay_changes.length() {
      let slot = self.delay_changes[n]
      slot.sample_offset = offset
      slot.time_cycles = time_cycles
      slot.feedback = feedback
    } else {
      self.delay_changes.push({ sample_offset: offset, time_cycles, feedback, })
    }
    self.delay_change_count = n + 1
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
  if !delay_time.is_absent() {
    self.delay_time_cycles = delay_time
  }
  let delay_fb = @control.ControlSource::value(
    controls.controls,
    @control.Control::DelayFeedback,
  )
  if !delay_fb.is_absent() {
    self.delay_feedback = delay_fb
  }
  if !delay_time.is_absent() || !delay_fb.is_absent() {
    self.record_delay_change(
      (sample - sample_begin).to_int(),
      delay_time,
      delay_fb,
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
fn zero_stereo_prefix(buf : @moondsp.StereoBuffer, count : Int32) -> Unit {
  let left = buf.left()
  let right = buf.right()
  for i in 0..<count {
    left.set(i, 0.0)
    right.set(i, 0.0)
  }
}

///|
fn accumulate_stereo_slice(
  dest : @moondsp.StereoBuffer,
  offset : Int32,
  src : @moondsp.StereoBuffer,
  count : Int32,
) -> Unit {
  let dl = dest.left()
  let dr = dest.right()
  let sl = src.left()
  let sr = src.right()
  for i in 0..<count {
    dl.set(offset + i, dl.get(offset + i) + sl.get(i))
    dr.set(offset + i, dr.get(offset + i) + sr.get(i))
  }
}

///|
fn sanitize_stereo(buf : @moondsp.StereoBuffer, count : Int32) -> Int32 {
  @moondsp.sanitize_buffer(buf.left(), count) +
  @moondsp.sanitize_buffer(buf.right(), count)
}

///|
/// Render all voice pools for `count` samples and accumulate into `output`
/// (starting at `offset`) and any active send buses.
fn PatternScheduler::render_pools_slice(
  self : PatternScheduler,
  offset : Int32,
  count : Int32,
  output : @moondsp.StereoBuffer,
  reverb_send : @moondsp.StereoBuffer?,
  delay_send : @moondsp.StereoBuffer?,
) -> Unit {
  let scratch_reverb = if reverb_send is Some(_) {
    Some(self.scratch_reverb_send)
  } else {
    None
  }
  let scratch_delay = if delay_send is Some(_) {
    Some(self.scratch_delay_send)
  } else {
    None
  }
  // WHY per-instrument scratch: each pool sanitizes its own output, so one
  // instrument's non-finite sample cannot erase another's contribution.
  for pool in self.pools {
    zero_stereo_prefix(self.scratch_output, count)
    if scratch_reverb is Some(buf) {
      zero_stereo_prefix(buf, count)
    }
    if scratch_delay is Some(buf) {
      zero_stereo_prefix(buf, count)
    }
    pool.process(
      self.contexts[count],
      output=self.scratch_output,
      reverb_send?=scratch_reverb,
      delay_send?=scratch_delay,
    )
    self.last_sanitized_count += pool.last_sanitized_count()
    accumulate_stereo_slice(output, offset, self.scratch_output, count)
    if reverb_send is Some(dest) {
      accumulate_stereo_slice(dest, offset, self.scratch_reverb_send, count)
    }
    if delay_send is Some(dest) {
      accumulate_stereo_slice(dest, offset, self.scratch_delay_send, count)
    }
  }
}

///|
/// Render to an event boundary using preallocated buffers and contexts.
fn PatternScheduler::render_until(
  self : PatternScheduler,
  cursor : Int64,
  stop : Int64,
  sample_begin : Int64,
  output : @moondsp.StereoBuffer,
  reverb_send : @moondsp.StereoBuffer?,
  delay_send : @moondsp.StereoBuffer?,
) -> Int64 {
  let mut cursor = cursor
  while cursor < stop {
    self.active_notes.expire_at_sample(self.pools, cursor)
    let next = self.active_notes.next_end_sample(stop)
    let count = (next - cursor).to_int()
    let offset = (cursor - sample_begin).to_int()
    self.render_pools_slice(offset, count, output, reverb_send, delay_send)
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
  output : @moondsp.StereoBuffer,
  reverb_send : @moondsp.StereoBuffer?,
  delay_send : @moondsp.StereoBuffer?,
) -> @transport.ClockExhausted? {
  self.block_start_delay_time = self.delay_time_cycles
  self.block_start_delay_feedback = self.delay_feedback
  self.delay_change_count = 0
  let sounding = self.playback_state.sounding_at(num, den)
  self.active_notes.expire_at_sample(self.pools, sample_begin)
  let sample_end = self.clock.sample()
  output.fill(0.0)
  if reverb_send is Some(bus) {
    bus.fill(0.0)
  }
  if delay_send is Some(bus) {
    bus.fill(0.0)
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
        cursor, start, sample_begin, output, reverb_send, delay_send,
      )
      if self.start_note(sourced, whole, start, sample_begin) is Some(e) {
        return Some(e)
      }
    }
    self.query_events.clear()
  }
  ignore(
    self.render_until(
      cursor, sample_end, sample_begin, output, reverb_send, delay_send,
    ),
  )
  None
}

///|
/// Render one stereo block from the current playback snapshot into `output`,
/// optionally writing post-pan, pre-master-gain `reverb_send` and `delay_send`
/// buses in the same pass. All provided buffers must have at least the block
/// size with non-overlapping storage.
pub fn PatternScheduler::render_block(
  self : PatternScheduler,
  output~ : @moondsp.StereoBuffer,
  reverb_send? : @moondsp.StereoBuffer,
  delay_send? : @moondsp.StereoBuffer,
) -> @transport.ClockExhausted? {
  self.render_snapshot_outputs(output, reverb_send, delay_send)
}

///|
/// Last shared delay time in cycles seen on note onset, or absent before any.
/// Allocates nothing.
pub fn PatternScheduler::delay_time_cycles(
  self : PatternScheduler,
) -> @control.ControlValue {
  self.delay_time_cycles
}

///|
/// Last shared delay feedback seen on note onset, or absent before any.
/// Allocates nothing.
pub fn PatternScheduler::delay_feedback(
  self : PatternScheduler,
) -> @control.ControlValue {
  self.delay_feedback
}

///|
/// Shared delay time in cycles at the start of the most recently rendered block
/// (before any note-on inside that block), or absent before any. Allocates nothing.
pub fn PatternScheduler::block_start_delay_time_cycles(
  self : PatternScheduler,
) -> @control.ControlValue {
  self.block_start_delay_time
}

///|
/// Shared delay feedback at the start of the most recently rendered block
/// (before any note-on inside that block), or absent before any. Allocates nothing.
pub fn PatternScheduler::block_start_delay_feedback(
  self : PatternScheduler,
) -> @control.ControlValue {
  self.block_start_delay_feedback
}

///|
/// Number of distinct sample offsets within the most recent rendered block at
/// which note onsets changed shared delay parameters.
pub fn PatternScheduler::delay_change_count(self : PatternScheduler) -> Int32 {
  self.delay_change_count
}

///|
/// Shared delay parameter change at `index` within the most recent rendered
/// block (`0 <= index < delay_change_count()`).
pub fn PatternScheduler::delay_change(
  self : PatternScheduler,
  index : Int32,
) -> DelayChange {
  self.delay_changes[index]
}

///|
/// Clear shared delay time and feedback overrides back to unset.
pub fn PatternScheduler::reset_delay_params(self : PatternScheduler) -> Unit {
  self.delay_time_cycles = @control.ControlValue::absent()
  self.delay_feedback = @control.ControlValue::absent()
  self.block_start_delay_time = @control.ControlValue::absent()
  self.block_start_delay_feedback = @control.ControlValue::absent()
  self.delay_change_count = 0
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
  output : @moondsp.StereoBuffer,
  reverb_send : @moondsp.StereoBuffer?,
  delay_send : @moondsp.StereoBuffer?,
) -> Unit {
  let count = self.ctx.block_size()
  output.fill(0.0)
  if reverb_send is Some(bus) {
    bus.fill(0.0)
  }
  if delay_send is Some(bus) {
    bus.fill(0.0)
  }
  self.render_pools_slice(0, count, output, reverb_send, delay_send)
  self.last_sanitized_count += sanitize_stereo(output, count)
  if reverb_send is Some(bus) {
    self.last_sanitized_count += sanitize_stereo(bus, count)
  }
  if delay_send is Some(bus) {
    self.last_sanitized_count += sanitize_stereo(bus, count)
  }
}

///|
fn PatternScheduler::render_snapshot_outputs(
  self : PatternScheduler,
  output : @moondsp.StereoBuffer,
  reverb_send : @moondsp.StereoBuffer?,
  delay_send : @moondsp.StereoBuffer?,
) -> @transport.ClockExhausted? {
  self.last_sanitized_count = 0
  // Stop advancing the musical clock once a finite song has reached its end
  // and all active notes have finished gating off; only pool releases remain.
  if self.active_notes.length() == 0 &&
    self.carried_sourced.is_empty() &&
    self.playback_state.is_finite_song_finished(self.clock) {
    self.render_pools_only(output, reverb_send, delay_send)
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
        sample_begin, num, den, output, reverb_send, delay_send,
      )
  }
  let size = self.ctx.block_size()
  if failed is Some(_) {
    output.fill(0.0)
    if reverb_send is Some(bus) {
      bus.fill(0.0)
    }
    if delay_send is Some(bus) {
      bus.fill(0.0)
    }
    self.kill_all_voices()
    self.active_notes.clear()
    self.carried_sourced.clear()
    self.carried_whole.clear()
    self.query_events.clear()
    self.last_sanitized_count = 0
  } else {
    self.last_sanitized_count += sanitize_stereo(output, size)
    if reverb_send is Some(bus) {
      self.last_sanitized_count += sanitize_stereo(bus, size)
    }
    if delay_send is Some(bus) {
      self.last_sanitized_count += sanitize_stereo(bus, size)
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
