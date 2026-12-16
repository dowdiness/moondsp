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
/// Evaluate arbitrary documents and edit policies offline. Only the
/// compiled scheduler is reachable from Player.
pub struct OfflineRenderer {
  priv clock : @transport.Clock
  priv sample_rate : @transport.SampleRate
  priv block_frames : @transport.BlockFrames
  priv ctx : @moondsp.DspContext
  priv mix : Mixer
  priv mut signal_observer : ((Int64, @identity.SourceAtomId, Double, Double) -> Unit)?
  priv mut rejected_notes : Int32
  priv carried_sourced : Array[@playback.PlaybackSourcedEvent]
  priv query_events : Array[@playback.PlaybackSourcedEvent]
  priv note_on_controls : NoteOnControls
  priv owner : VoicePools
  priv route : (@sound.Sound) -> PoolId
  priv active_notes : @voice_runtime.ActiveNotes
  priv playback_state : @playback.PlaybackState
  priv mut onset_observer : ((
    Int64,
    @pattern.EventWithOrigin[@score.ScoreEvent],
  ) -> Unit)?
  priv following : FollowingVoices
}

///|
///
/// `pools` holds every voice pool this scheduler plays, as they are now, and
/// `route` names the pool that plays a sound. All pools share one clock, one
/// accepted score, and one mix.
pub fn OfflineRenderer::OfflineRenderer(
  tempo~ : @transport.Tempo,
  ctx~ : @moondsp.DspContext,
  pools~ : VoicePools,
  route~ : (@sound.Sound) -> PoolId,
  duck_trigger? : PoolId,
) -> OfflineRenderer raise UnsupportedFormat {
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
  {
    clock,
    sample_rate,
    block_frames,
    ctx,
    owner,
    route,
    mix: Mixer(ctx, pools, duck_trigger_pool),
    carried_sourced: Array(capacity=256),
    query_events: Array(capacity=256),
    note_on_controls: {
      sound: None,
      controls: @pattern.Controls::fixed(@pattern.ControlMap::empty()),
      samples_per_cycle: 0.0,
      held: false,
    },
    active_notes: @voice_runtime.ActiveNotes(),
    playback_state: @playback.PlaybackState(),
    onset_observer: None,
    signal_observer: None,
    following: FollowingVoices(pools),
    rejected_notes: 0,
  }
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
fn OfflineRenderer::start_note(
  self : OfflineRenderer,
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
  guard physical_equal(id.owner, self.owner) &&
    id.index < self.mix.pools.length() else {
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
  let pool = self.mix.pools[instrument]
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
  if instrument == self.mix.duck_trigger_pool {
    self.mix.duck_envelope.trigger()
  }
  self.active_notes.push_note(instrument~, handle~, origin~, release~)
  self.follow_voice(instrument, handle, controls.controls)
  if self.onset_observer is Some(report) && sourced.source() is Some(source) {
    report(sample, source)
  }
  Completed
}

///|
/// Render to an event boundary using preallocated buffers and contexts.
fn OfflineRenderer::render_until(
  self : OfflineRenderer,
  cursor : Int64,
  stop : Int64,
  sample_begin : Int64,
  output : @moondsp.MutStereoView,
  reverb_send : @moondsp.MutStereoView,
  delay_send : @moondsp.MutStereoView,
) -> Int64 {
  let mut cursor = cursor
  while cursor < stop {
    self.active_notes.expire_at_sample(self.mix.pools, cursor)
    let next = self.active_notes.next_end_sample(stop)
    let count = (next - cursor).to_int()
    let offset = (cursor - sample_begin).to_int()
    self.mix.render_pools_slice(offset, count, output, reverb_send, delay_send)
    cursor = next
  }
  self.active_notes.expire_at_sample(self.mix.pools, cursor)
  cursor
}

///|
fn OfflineRenderer::process_block(
  self : OfflineRenderer,
  sample_begin : Int64,
  num : Int64,
  den : Int64,
  output : @moondsp.MutStereoView,
  reverb_send : @moondsp.MutStereoView,
  delay_send : @moondsp.MutStereoView,
) -> @transport.ClockStatus {
  let sounding = self.playback_state.sounding_at(num, den)
  self.active_notes.expire_at_sample(self.mix.pools, sample_begin)
  let sample_end = self.clock.sample()
  // Voices started earlier follow their buses from this block's start; a
  // voice starting inside the block begins from its own onset value.
  for pool in self.mix.pools {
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
pub fn OfflineRenderer::render(
  self : OfflineRenderer,
  output~ : @moondsp.MutStereoView,
  reverb_send~ : @moondsp.MutStereoView = @moondsp.MutStereoView::empty(),
  delay_send~ : @moondsp.MutStereoView = @moondsp.MutStereoView::empty(),
) -> @transport.ClockStatus {
  let mix = self.mix
  let size = self.ctx.block_size()
  mix.clear(output, reverb_send, delay_send)
  if self.carried_sourced.is_empty() &&
    self.playback_state.is_finite_song_finished(self.clock) &&
    self.active_note_count() == 0 &&
    !mix.pools.any(pool => pool.has_followers()) {
    mix.render_pools_slice(0, size, output, reverb_send, delay_send)
  } else {
    let sample_begin = self.clock.sample()
    let pos = self.clock.position()
    if self.clock.advance(self.ctx.block_size().reinterpret_as_uint())
      is Exhausted ||
      self.process_block(
        sample_begin,
        pos.num,
        pos.den,
        output,
        reverb_send,
        delay_send,
      )
      is Exhausted {
      mix.clear(output, reverb_send, delay_send)
      self.clear_voices()
      return Exhausted
    }
  }
  mix.finish(size, output, reverb_send, delay_send)
  Completed
}

///|
fn OfflineRenderer::clear_voices(self : OfflineRenderer) -> Unit {
  self.mix.silence()
  self.following.forget_all()
  self.active_notes.clear()
  self.carried_sourced.clear()
  self.query_events.clear()
}

///|
pub fn OfflineRenderer::last_sanitized_count(self : OfflineRenderer) -> Int32 {
  self.mix.last_sanitized_count
}

///|
pub fn OfflineRenderer::active_note_count(self : OfflineRenderer) -> Int32 {
  self.active_notes.length()
}

///|
pub fn OfflineRenderer::rejected_note_count(self : OfflineRenderer) -> Int32 {
  self.rejected_notes
}
