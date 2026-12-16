///|
/// What a voice reads at note-on: the event's controls, the pitch of a note
/// or sample as `Note` (ADR-0022), and a sample's number as `SampleNumber`
/// (ADR-0026 Decision 1).
let empty_duck_array : FixedArray[Float] = []

///|
priv struct NoteOnControls {
  mut sound : @sound.Sound?
  mut controls : @pattern.Controls
  mut samples_per_cycle : Double
  mut held : Bool
}

///|
fn NoteOnControls::value(
  self : NoteOnControls,
  key : @control.Control,
) -> @control.ControlValue {
  match (key, self.sound) {
    (Decay, _) if self.held => @control.ControlValue(0.0)
    (Sustain, _) if self.held => @control.ControlValue(1.0)
    (Note, Some(Note(_, pitch~) | Play(_, pitch~))) =>
      @control.ControlValue(pitch)
    (SampleNumber, Some(Play(sample, ..))) =>
      @control.ControlValue(sample.number().to_double())
    (LoopCycles, _) => {
      let cycles = self.controls.value(LoopCycles)
      if cycles.is_absent() {
        cycles
      } else {
        @control.ControlValue(cycles.unwrap_or(0.0) * self.samples_per_cycle)
      }
    }
    _ => self.controls.value(key)
  }
}

///|
fn NoteOnControls::reader(
  self : NoteOnControls,
  key : @control.Control,
) -> ((Int64, Int64) -> @control.ControlValue)? {
  guard key.follows() else { return None }
  self.controls.reader(key)
}

///|
pub struct PatternScheduler {
  priv clock : @transport.Clock
  priv sample_rate : @transport.SampleRate
  priv block_frames : @transport.BlockFrames
  /// The longest span one of its blocks can query, at any tempo it accepts.
  priv max_query_window : @pattern.QueryWindow
  priv scratch_output : @moondsp.StereoBuffer
  priv scratch_reverb_send : @moondsp.StereoBuffer
  priv scratch_delay_send : @moondsp.StereoBuffer
  priv scratch_duck : @moondsp.AudioBuffer
  priv duck_envelope : @moondsp.DuckEnvelope
  priv duck_trigger_pool : Int32
  priv carried_sourced : Array[@playback.PlaybackSourcedEvent]
  priv query_events : Array[@playback.PlaybackSourcedEvent]
  priv note_on_controls : NoteOnControls
  priv ctx : @moondsp.DspContext
  priv owner : VoicePools
  priv pools : Array[@moondsp.VoicePool[@control.Control]]
  priv route : (@sound.Sound) -> PoolId
  priv active_notes : @voice_runtime.ActiveNotes
  priv compiled : CompiledPlayback
  priv playback_state : @playback.PlaybackState
  priv mut onset_observer : ((
    Int64,
    @pattern.EventWithOrigin[@score.ScoreEvent],
  ) -> Unit)?
  priv mut signal_observer : ((Int64, @identity.SourceAtomId, Double, Double) -> Unit)?
  priv following : FollowingVoices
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
  route~ : (@sound.Sound) -> PoolId,
  duck_trigger? : PoolId,
) -> PatternScheduler raise UnsupportedFormat {
  let owner = pools
  let pools = owner.pools.copy()
  let sample_rate = @transport.SampleRate(ctx.sample_rate().hz()) catch {
    _ => raise UnsupportedSampleRate
  }
  let block_frames = @transport.BlockFrames(ctx.block_size()) catch {
    _ => raise UnsupportedBlockSize
  }
  let duck_trigger_pool = match duck_trigger {
    Some(id) if physical_equal(id.owner, owner) &&
      id.index >= 0 &&
      id.index < pools.length() => id.index
    _ => -1
  }
  let clock = @transport.Clock::at_start(tempo, sample_rate)
  let max_query_window = max_query_window_for(sample_rate~, frames=block_frames)
  {
    clock,
    sample_rate,
    block_frames,
    max_query_window,
    scratch_output: ctx.make_stereo_buffer(),
    scratch_reverb_send: ctx.make_stereo_buffer(),
    scratch_delay_send: ctx.make_stereo_buffer(),
    scratch_duck: ctx.make_buffer(),
    duck_envelope: @moondsp.DuckEnvelope::default(ctx.sample_rate()),
    duck_trigger_pool,
    carried_sourced: Array(capacity=256),
    query_events: Array(capacity=256),
    note_on_controls: {
      sound: None,
      controls: @pattern.Controls::fixed(@pattern.ControlMap::empty()),
      samples_per_cycle: 0.0,
      held: false,
    },
    ctx,
    owner,
    pools,
    route,
    active_notes: @voice_runtime.ActiveNotes(),
    compiled: CompiledPlayback(pools, clock, block_frames),
    playback_state: @playback.PlaybackState(),
    onset_observer: None,
    signal_observer: None,
    following: FollowingVoices(pools),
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
  let gate_ratio_val = controls.value(GateRatio)
  if gate_ratio_val.is_absent() {
    return Some(Play(Full))
  }
  let ratio = gate_ratio_val.unwrap_or(1.0)
  if ratio == 0.0 {
    if controls.value(Hold).is_absent() {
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
/// Validated `.hold(...)` duration for a note, parsed once before note-on.
#valtype
priv enum HoldDuration {
  NotHeld
  Held(Double)
}

///|
/// Parse `.hold(...)` semantics for a pool: when the pool binds all four ADSR
/// keys (`Attack`, `Decay`, `Sustain`, `Release`) and the note gives `Hold`,
/// validate `Attack` and `Hold` and return `Some(Held(attack + hold))`, or
/// `None` when either value is missing or out of domain.
fn resolve_held_note(
  controls : @pattern.Controls,
  pool : @moondsp.VoicePool[@control.Control],
) -> HoldDuration? {
  let hold_val = controls.value(Hold)
  guard !hold_val.is_absent() &&
    pool.bindings(Attack) is Some(_) &&
    pool.bindings(Decay) is Some(_) &&
    pool.bindings(Sustain) is Some(_) &&
    pool.bindings(Release) is Some(_) else {
    return Some(NotHeld)
  }
  let given_attack = controls.value(Attack)
  let attack = if !given_attack.is_absent() {
    given_attack.unwrap_or(0.0)
  } else if pool.default_value(Attack) is Some(default_attack) {
    default_attack
  } else {
    return None
  }
  let hold = hold_val.unwrap_or(0.0)
  guard @control.Control::Attack.admits(attack) &&
    @control.Control::Hold.admits(hold) else {
    return None
  }
  Some(Held(attack + hold))
}

///|
/// Pure release decision and end-sample calculation for a note.
/// Returns `None` when the clock cannot represent the note's onset or release
/// sample.
fn resolve_note_release(
  hold : HoldDuration,
  start : Int64,
  whole : @pattern.TimeSpan,
  span_gate : SpanGate,
  sample_rate_hz : Double,
  clock : @transport.Clock,
) -> @voice_runtime.NoteRelease? {
  match hold {
    Held(hold_seconds) => {
      let samples = physical_samples(hold_seconds, sample_rate_hz)
      guard start <= 9223372036854775807L - samples else { return None }
      Some(@voice_runtime.NoteRelease::fixed(start + samples))
    }
    NotHeld => {
      guard @transport.reachable(whole.end_) is Some(end_) else { return None }
      let raw_end = clock.sample_at(end_)
      match span_gate {
        Scaled(ratio) => {
          guard @transport.reachable(whole.begin) is Some(begin) else {
            return None
          }
          let end_sample = @voice_runtime.scaled_gate_end(start, raw_end, ratio)
          Some(
            @voice_runtime.NoteRelease::scaled(end_sample, begin, end_, ratio),
          )
        }
        Full => Some(@voice_runtime.NoteRelease::musical(raw_end, end_))
      }
    }
  }
}

///|
fn PatternScheduler::start_note(
  self : PatternScheduler,
  sourced : @playback.PlaybackSourcedEvent,
  whole : @pattern.TimeSpan,
  sample : Int64,
) -> @transport.ClockStatus {
  let event = sourced.event()
  // The pool's bindings decide what each key sets and in which unit.
  let controls = self.note_on_controls
  controls.sound = Some(event.value.sound)
  controls.controls = sourced.controls()
  controls.samples_per_cycle = 240.0 /
    self.clock.tempo().bpm() *
    self.ctx.sample_rate().hz()
  let id = (self.route)(event.value.sound)
  guard physical_equal(id.owner, self.owner) && id.index < self.pools.length() else {
    self.rejected_notes += 1
    return Completed
  }
  let span_gate = match parse_gate_policy(controls.controls) {
    Some(Skip) => return Completed
    Some(Play(span_gate)) => span_gate
    None => {
      self.rejected_notes += 1
      return Completed
    }
  }
  let instrument = id.index
  let pool = self.pools[instrument]
  guard resolve_held_note(controls.controls, pool) is Some(hold) else {
    self.rejected_notes += 1
    return Completed
  }
  guard resolve_note_release(
      hold,
      sample,
      whole,
      span_gate,
      self.ctx.sample_rate().hz(),
      self.clock,
    )
    is Some(release) else {
    return Exhausted
  }
  controls.held = hold is Held(_)
  guard pool.note_on(
      controls,
      value=NoteOnControls::value,
      reader=NoteOnControls::reader,
    )
    is Started(handle) else {
    self.rejected_notes += 1
    return Completed
  }
  let origin = sourced.origin()
  if instrument == self.duck_trigger_pool {
    self.duck_envelope.trigger()
  }
  self.active_notes.push_note(instrument~, handle~, origin~, release~)
  self.follow_voice(instrument, handle, controls.controls)
  if self.onset_observer is Some(report) && sourced.source() is Some(source) {
    report(sample, source)
  }
  Completed
}

///|
fn accumulate_stereo_slice(
  dest : @moondsp.MutStereoView,
  offset : Int32,
  src : @moondsp.StereoBuffer,
  count : Int32,
) -> Unit {
  let dl = dest.left()
  let dr = dest.right()
  let sl = src.left()
  let sr = src.right()
  for i in 0..<count {
    dl[offset + i] = dl[offset + i] + sl.get(i)
    dr[offset + i] = dr[offset + i] + sr.get(i)
  }
}

///|
fn sanitize_stereo(buf : @moondsp.MutStereoView, count : Int32) -> Int32 {
  let clamped = if count > buf.length() {
    buf.length()
  } else if count < 0 {
    0
  } else {
    count
  }
  @moondsp.sanitize_buffer(buf.left().mut_view(end=clamped)) +
  @moondsp.sanitize_buffer(buf.right().mut_view(end=clamped))
}

///|
/// Render all voice pools for `count` samples and accumulate into `output`
/// (starting at `offset`) and any active send buses.
fn PatternScheduler::render_pools_slice(
  self : PatternScheduler,
  offset : Int32,
  count : Int32,
  output : @moondsp.MutStereoView,
  reverb_send : @moondsp.MutStereoView,
  delay_send : @moondsp.MutStereoView,
) -> Unit {
  let has_reverb = reverb_send.length() > 0
  let has_delay = delay_send.length() > 0
  let scratch_out = self.scratch_output.mut_view(end=count)
  let scratch_reverb = if has_reverb {
    self.scratch_reverb_send.mut_view(end=count)
  } else {
    @moondsp.MutStereoView::empty()
  }
  let scratch_delay = if has_delay {
    self.scratch_delay_send.mut_view(end=count)
  } else {
    @moondsp.MutStereoView::empty()
  }
  let active_duck_envelope = if self.duck_envelope.is_active() {
    self.duck_envelope.fill(self.scratch_duck.mut_view(end=count))
    self.scratch_duck.view(end=count)
  } else {
    empty_duck_array[:]
  }
  // WHY per-instrument scratch: each pool sanitizes its own output, so one
  // instrument's non-finite sample cannot erase another's contribution.
  for pool_index, pool in self.pools {
    scratch_out.fill(0.0)
    if has_reverb {
      scratch_reverb.fill(0.0)
    }
    if has_delay {
      scratch_delay.fill(0.0)
    }
    // The trigger pool itself never self-ducks, so applying .duck(...) to a
    // stack containing the kick leaves the kick full-scale.
    let pool_duck_envelope = if pool_index == self.duck_trigger_pool {
      empty_duck_array[:]
    } else {
      active_duck_envelope
    }
    pool.process(
      output=scratch_out,
      reverb_send=scratch_reverb,
      delay_send=scratch_delay,
      duck_envelope=pool_duck_envelope,
    )
    self.last_sanitized_count += pool.last_sanitized_count()
    accumulate_stereo_slice(output, offset, self.scratch_output, count)
    if has_reverb {
      accumulate_stereo_slice(
        reverb_send,
        offset,
        self.scratch_reverb_send,
        count,
      )
    }
    if has_delay {
      accumulate_stereo_slice(
        delay_send,
        offset,
        self.scratch_delay_send,
        count,
      )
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
  output : @moondsp.MutStereoView,
  reverb_send : @moondsp.MutStereoView,
  delay_send : @moondsp.MutStereoView,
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
  output : @moondsp.MutStereoView,
  reverb_send : @moondsp.MutStereoView,
  delay_send : @moondsp.MutStereoView,
) -> @transport.ClockStatus {
  let sounding = self.playback_state.sounding_at(num, den)
  self.active_notes.expire_at_sample(self.pools, sample_begin)
  let sample_end = self.clock.sample()
  output.fill(0.0)
  if reverb_send.length() > 0 {
    reverb_send.fill(0.0)
  }
  if delay_send.length() > 0 {
    delay_send.fill(0.0)
  }
  // Voices started earlier follow their buses from this block's start; a
  // voice starting inside the block begins from its own onset value.
  for pool in self.pools {
    pool.update_follows(num, den)
  }
  self.observe_followed(num, den, sample_begin)
  for sourced in self.carried_sourced {
    if self.start_note(sourced, sourced.event().whole.unwrap(), sample_begin)
      is Exhausted {
      return Exhausted
    }
  }
  self.carried_sourced.clear()
  let mut cursor = sample_begin
  if sounding is Some(run) {
    let end_pos = self.clock.position()
    let end_num = end_pos.num
    let end_den = end_pos.den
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
        return Exhausted
      }
      let start = self.clock.sample_at(begin)
      if start == sample_end {
        self.carried_sourced.push(sourced)
        continue
      }
      cursor = self.render_until(
        cursor, start, sample_begin, output, reverb_send, delay_send,
      )
      if self.start_note(sourced, whole, start) is Exhausted {
        return Exhausted
      }
    }
    self.query_events.clear()
  }
  ignore(
    self.render_until(
      cursor, sample_end, sample_begin, output, reverb_send, delay_send,
    ),
  )
  Completed
}

///|
/// Render one stereo block from the current playback snapshot into `output`,
/// optionally writing post-pan, pre-master-gain `reverb_send` and `delay_send`
/// buses in the same pass. All provided buffers must have at least the block
/// size with non-overlapping storage.
pub fn PatternScheduler::process(
  self : PatternScheduler,
  output~ : @moondsp.MutStereoView,
  reverb_send~ : @moondsp.MutStereoView = @moondsp.MutStereoView::empty(),
  delay_send~ : @moondsp.MutStereoView = @moondsp.MutStereoView::empty(),
) -> @transport.ClockStatus {
  self.render_snapshot_outputs(output, reverb_send, delay_send)
}

///|
/// Number of non-finite samples replaced with 0.0 during the most recent
/// process() call anywhere in the output it hands out: by itself and by
/// what it rendered. Returns 0 if output was clean.
pub fn PatternScheduler::last_sanitized_count(self : PatternScheduler) -> Int32 {
  self.last_sanitized_count
}

///|
fn PatternScheduler::render_pools_only(
  self : PatternScheduler,
  output : @moondsp.MutStereoView,
  reverb_send : @moondsp.MutStereoView,
  delay_send : @moondsp.MutStereoView,
) -> Unit {
  let count = self.ctx.block_size()
  output.fill(0.0)
  if reverb_send.length() > 0 {
    reverb_send.fill(0.0)
  }
  if delay_send.length() > 0 {
    delay_send.fill(0.0)
  }
  self.render_pools_slice(0, count, output, reverb_send, delay_send)
  self.last_sanitized_count += sanitize_stereo(output, count)
  if reverb_send.length() > 0 {
    self.last_sanitized_count += sanitize_stereo(reverb_send, count)
  }
  if delay_send.length() > 0 {
    self.last_sanitized_count += sanitize_stereo(delay_send, count)
  }
}

///|
fn PatternScheduler::render_snapshot_outputs(
  self : PatternScheduler,
  output : @moondsp.MutStereoView,
  reverb_send : @moondsp.MutStereoView,
  delay_send : @moondsp.MutStereoView,
) -> @transport.ClockStatus {
  self.last_sanitized_count = 0
  // A releasing voice still samples the original score's clock.
  let packed = @read.current(self.compiled.run) is Some(_) ||
    self.compiled.end is Some(_) ||
    self.compiled.stop >= 0L
  let finished = if packed {
    @read.current(self.compiled.run) is None && self.compiled.carried == 0
  } else {
    self.carried_sourced.is_empty() &&
    self.playback_state.is_finite_song_finished(self.clock)
  }
  if finished &&
    self.active_note_count() == 0 &&
    !self.pools.any(pool => pool.has_followers()) {
    self.render_pools_only(output, reverb_send, delay_send)
    return Completed
  }
  let status = if packed {
    self.render_compiled(output, reverb_send, delay_send)
  } else {
    let sample_begin = self.clock.sample()
    let pos = self.clock.position()
    let num = pos.num
    let den = pos.den
    match self.clock.advance(self.ctx.block_size().reinterpret_as_uint()) {
      Exhausted => @transport.ClockStatus::Exhausted
      Completed =>
        self.process_block(
          sample_begin, num, den, output, reverb_send, delay_send,
        )
    }
  }
  let size = self.ctx.block_size()
  if status is Exhausted {
    output.fill(0.0)
    if reverb_send.length() > 0 {
      reverb_send.fill(0.0)
    }
    if delay_send.length() > 0 {
      delay_send.fill(0.0)
    }
    self.silence_all_voices()
    self.compiled.reset()
    self.duck_envelope.reset()
    self.active_notes.clear()
    self.carried_sourced.clear()
    self.query_events.clear()
    self.last_sanitized_count = 0
  } else {
    self.last_sanitized_count += sanitize_stereo(output, size)
    if reverb_send.length() > 0 {
      self.last_sanitized_count += sanitize_stereo(reverb_send, size)
    }
    if delay_send.length() > 0 {
      self.last_sanitized_count += sanitize_stereo(delay_send, size)
    }
  }
  status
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
