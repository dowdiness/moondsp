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
  priv attacks : Array[Attack]
  priv note_on_controls : NoteOnControls
  priv owner : VoicePools
  priv route : (@sound.Sound) -> PoolId
  priv require_sample : ((@sound.Sample) -> Unit raise SampleError)?
  priv active_notes : @voice_runtime.ActiveNotes
  priv playback_state : @playback.PlaybackState
  priv mut onset_observer : ((
    Int64,
    @pattern.SnapshotEvent[@score.ScoreEvent, @pattern.EventOrigin],
  ) -> Unit)?
  priv following : FollowingVoices
}

///|
///
/// `pools` holds every voice pool this scheduler plays, as they are now, and
/// `route` names the pool that plays a sound. All pools share one clock, one
/// accepted score, and one mix. A sampler can require a waveform before
/// the renderer accepts the block or dispatches any of its notes.
pub fn OfflineRenderer::OfflineRenderer(
  tempo~ : @transport.Tempo,
  ctx~ : @moondsp.DspContext,
  pools~ : VoicePools,
  route~ : (@sound.Sound) -> PoolId,
  require_sample? : (@sound.Sample) -> Unit raise SampleError,
  duck_trigger? : PoolId,
) -> OfflineRenderer raise SetupError {
  let (sample_rate, block_frames) = transport_format(ctx)
  let owner = pools
  let pools = owner.pools.copy()
  let duck_trigger_pool = duck_trigger.map(id => {
    guard physical_equal(id.owner, owner) else {
      raise SetupError::InvalidDuckTrigger
    }
    id.index
  })
  let clock = @transport.Clock::at_start(tempo, sample_rate)
  {
    clock,
    sample_rate,
    block_frames,
    ctx,
    owner,
    route,
    require_sample,
    mix: Mixer(ctx, pools, duck_trigger_pool),
    carried_sourced: Array(capacity=256),
    query_events: Array(capacity=256),
    attacks: Array(capacity=256),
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
/// The gate decision is made once, before consulting a sample loader.
#valtype
priv enum GatePolicy {
  Skip
  Reject
  Play(SpanGate)
}

///|
fn parse_gate_policy(controls : @pattern.Controls) -> GatePolicy {
  let ratio = controls.value(GateRatio).unwrap_or(1.0)
  if ratio == 0.0 {
    if controls.value(Hold).is_absent() {
      Skip
    } else {
      Play(Full)
    }
  } else if ratio == 1.0 {
    Play(Full)
  } else {
    match @voice_runtime.OpenUnitRatio::from_double(ratio) {
      Some(open) => Play(Scaled(open))
      None => Reject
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
/// An attack is ready to dispatch. Its gate, destination and release were
/// resolved together, before the block touched the voices or the clock.
#valtype
priv struct Attack {
  source : @playback.PlaybackSourcedEvent
  sample : Int64
  instrument : Int32
  held : Bool
  release : @voice_runtime.NoteRelease
}

///|
fn OfflineRenderer::start_note(self : OfflineRenderer, note : Attack) -> Unit {
  let { source: sourced, sample, instrument, held, release, } = note
  let pool = self.mix.pools[instrument]
  let controls = self.note_on_controls
  controls.sound = Some(sourced.event().value.sound)
  controls.controls = sourced.controls()
  controls.samples_per_cycle = 240.0 /
    self.clock.tempo().bpm() *
    self.ctx.sample_rate().hz()
  controls.held = held
  let signals = OfflineSignals(
    controls.controls,
    sourced.material_start(),
    self.signal_observer is Some(_),
  )
  guard pool.note_following(controls, value=NoteOnControls::value, signals=_ => {
      signals.source()
    })
    is Started(handle) else {
    self.rejected_notes += 1
    return
  }
  let origin = sourced.origin()
  if self.mix.is_trigger(instrument) {
    self.mix.duck_envelope.trigger()
  }
  self.active_notes.push_note(instrument~, handle~, origin~, release~)
  self.following.attach(instrument, handle, signals)
  if self.onset_observer is Some(report) && sourced.source() is Some(source) {
    report(sample, source)
  }
}

///|
/// Render to an event boundary using preallocated buffers and contexts.
fn OfflineRenderer::render_until(
  self : OfflineRenderer,
  cursor : Int64,
  stop : Int64,
  sample_begin : Int64,
  update : (Int64, @time.Rational)?,
  output : @moondsp.MutStereoView,
  reverb_send : @moondsp.MutStereoView,
  delay_send : @moondsp.MutStereoView,
) -> Int64 raise @pattern.QueryError {
  let mut cursor = cursor
  self.active_notes.expire_at_sample(self.mix.pools, cursor)
  while cursor < stop {
    let limit = match update {
      Some((at, _)) if at > cursor => stop.min(at)
      _ => stop
    }
    let next = self.active_notes.next_end_sample(limit)
    let count = (next - cursor).to_int()
    let offset = (cursor - sample_begin).to_int()
    self.mix.render_pools_slice(offset, count, output, reverb_send, delay_send)
    cursor = next
    self.active_notes.expire_at_sample(self.mix.pools, cursor)
    if update is Some((at, time)) && cursor == at {
      self.sample_followers(time, at)
    }
  }
  cursor
}

///|
pub(all) suberror OfflineRenderError {
  TimeOverflow
  Sample(SampleError)
}

///|
pub fn OfflineRenderError::message(self : OfflineRenderError) -> String {
  match self {
    TimeOverflow => "a musical time could not be represented"
    Sample(problem) => problem.message()
  }
}

///|
#valtype
priv enum AttackDecision {
  Skip
  Reject
  Play(Attack)
  Exhausted
}

///|
/// Decide on one attack from its controls, clock and routing. A closed
/// gate never consults the routing table. No voice or waveform is touched.
fn decide_attack(
  source : @playback.PlaybackSourcedEvent,
  sample : Int64,
  clock : @transport.Clock,
  sample_rate : @transport.SampleRate,
  destination : (@sound.Sound) -> (Int32, @moondsp.VoicePool[@control.Control])?,
) -> AttackDecision {
  let controls = source.controls()
  let gate = match parse_gate_policy(controls) {
    Skip => return Skip
    Reject => return Reject
    Play(gate) => gate
  }
  let event = source.event()
  let sound = event.value.sound
  // NaN is also the control map's missing-value marker.
  if sound is (Note(_, pitch~) | Play(_, pitch~)) && !pitch.is_finite() {
    return Reject
  }
  guard destination(sound) is Some((instrument, pool)) &&
    resolve_held_note(controls, pool) is Some(hold) else {
    return Reject
  }
  guard resolve_note_release(
      hold,
      sample,
      event.whole.unwrap(),
      gate,
      sample_rate.hz(),
      clock,
    )
    is Some(release) else {
    return Exhausted
  }
  Play({ source, sample, instrument, held: hold is Held(_), release, })
}

///|
/// The index is meaningful only in the original routing table. A host may
/// have added other pools after this renderer took its snapshot.
fn OfflineRenderer::destination(
  self : OfflineRenderer,
  sound : @sound.Sound,
) -> (Int32, @moondsp.VoicePool[@control.Control])? {
  let id = (self.route)(sound)
  guard physical_equal(id.owner, self.owner) &&
    self.mix.pools.get(id.index) is Some(pool) else {
    return None
  }
  Some((id.index, pool))
}

///|
/// Collect a block in scratch space. Refusals and carry are committed
/// together with the playback edit, after the block succeeds.
#valtype
priv struct BlockPlan {
  rejected : Int32
  carry_from : Int32
}

///|
fn OfflineRenderer::schedule_attacks(
  self : OfflineRenderer,
  sample_end : Int64,
) -> BlockPlan? {
  let events = self.query_events
  sort_events_by_onset(events)
  let destination = sound => self.destination(sound)
  let mut carry_from = events.length()
  let mut rejected = 0
  for i, source in events {
    let event = source.event()
    let whole = event.whole.unwrap()
    guard @transport.reachable(whole.begin) is Some(begin) else { return None }
    let sample = if i < self.carried_sourced.length() {
      self.clock.sample()
    } else {
      self.clock.sample_at(begin)
    }
    // Fractional onsets rounded to the next block need no waveform yet.
    if sample == sample_end {
      carry_from = i
      break
    }
    match
      decide_attack(source, sample, self.clock, self.sample_rate, destination) {
      Skip => ()
      Reject => rejected += 1
      Play(note) => self.attacks.push(note)
      Exhausted => return None
    }
  }
  Some({ rejected, carry_from, })
}

///|
fn OfflineRenderer::load_waveforms(
  self : OfflineRenderer,
) -> Unit raise SampleError {
  guard self.require_sample is Some(check) else { return }
  for note in self.attacks {
    if note.source.event().value.sound is Play(waveform, ..) {
      check(waveform)
    }
  }
}

///|
fn OfflineRenderer::process_block(
  self : OfflineRenderer,
  arc : @pattern.TimeSpan,
  frames : Int32,
  output : @moondsp.MutStereoView,
  reverb_send : @moondsp.MutStereoView,
  delay_send : @moondsp.MutStereoView,
) -> @transport.ClockStatus raise OfflineRenderError {
  let sample_begin = self.clock.sample()
  let sample_end = sample_begin + frames.to_int64()
  let next = self.playback_state.preview(arc.begin)
  defer self.query_events.clear()
  defer self.attacks.clear()
  // Carried events precede every fresh onset and keep their original source.
  for source in self.carried_sourced {
    self.query_events.push(source)
  }
  if next.run is Some(run) && !run.ended() {
    run.query_into(arc, onsets_only=true, self.query_events) catch {
      TimeOverflow => raise OfflineRenderError::TimeOverflow
    }
  }
  guard self.schedule_attacks(sample_end) is Some(plan) else {
    return Exhausted
  }
  self.load_waveforms() catch {
    error => raise Sample(error)
  }
  let status = self.render_events(
    arc.begin,
    frames,
    output,
    reverb_send,
    delay_send,
  ) catch {
    TimeOverflow => raise OfflineRenderError::TimeOverflow
  }
  if status is Completed {
    self.rejected_notes += plan.rejected
    self.carried_sourced.clear()
    for i in plan.carry_from..<self.query_events.length() {
      self.carried_sourced.push(self.query_events[i])
    }
    self.playback_state.commit(next)
  }
  status
}

///|
fn OfflineRenderer::render_events(
  self : OfflineRenderer,
  begin : @time.Rational,
  frames : Int32,
  output : @moondsp.MutStereoView,
  reverb_send : @moondsp.MutStereoView,
  delay_send : @moondsp.MutStereoView,
) -> @transport.ClockStatus raise @pattern.QueryError {
  let sample_begin = self.clock.sample()
  let sample_end = sample_begin + frames.to_int64()
  self.active_notes.expire_at_sample(self.mix.pools, sample_begin)
  // At most one update is due in a block. When a read straddles it,
  // release old notes and sample their controls before new onsets there.
  let offset = control_offset(sample_begin, self.ctx.block_size())
  let update = if offset == 0 {
    self.sample_followers(begin, sample_begin)
    None
  } else if offset < frames {
    let prefix = try! @transport.BlockFrames(offset)
    guard self.clock.block_end(prefix) is Some(time) else { return Exhausted }
    Some((sample_begin + offset.to_int64(), time))
  } else {
    None
  }
  let mut cursor = sample_begin
  for note in self.attacks {
    cursor = self.render_until(
      cursor,
      note.sample,
      sample_begin,
      update,
      output,
      reverb_send,
      delay_send,
    )
    self.start_note(note)
  }
  ignore(
    self.render_until(
      cursor, sample_end, sample_begin, update, output, reverb_send, delay_send,
    ),
  )
  self.clock.advance(frames.reinterpret_as_uint())
}

///|
/// Evaluate one block, including custom callbacks. A shorter output view
/// bounds both the query and the clock advance. A failed query cannot
/// publish a partial block, consume an edit or advance the clock. A time
/// overflow silences the voices. For a missing sample, install it and retry.
pub fn OfflineRenderer::render(
  self : OfflineRenderer,
  output~ : @moondsp.MutStereoView,
  reverb_send~ : @moondsp.MutStereoView = @moondsp.MutStereoView::empty(),
  delay_send~ : @moondsp.MutStereoView = @moondsp.MutStereoView::empty(),
) -> @transport.ClockStatus raise OfflineRenderError {
  let mix = self.mix
  let size = output.length().min(self.ctx.block_size())
  mix.clear(output, reverb_send, delay_send)
  guard size > 0 else { return Completed }
  if self.carried_sourced.is_empty() &&
    self.playback_state.is_finite_song_finished(self.clock) &&
    self.active_note_count() == 0 &&
    !mix.pools.any(pool => pool.has_followers()) {
    mix.render_pools_slice(0, size, output, reverb_send, delay_send)
  } else {
    let window = try! @transport.BlockFrames(size)
    guard self.clock.block_end(window) is Some(end_) else {
      self.clear_voices()
      return Exhausted
    }
    let status = self.process_block(
      @pattern.TimeSpan(self.clock.position(), end_),
      size,
      output,
      reverb_send,
      delay_send,
    ) catch {
      TimeOverflow => {
        mix.clear(output, reverb_send, delay_send)
        self.clear_voices()
        raise TimeOverflow
      }
      problem => raise problem
    }
    if status is Exhausted {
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
