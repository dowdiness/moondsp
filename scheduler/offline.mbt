///|
/// One-shot offline renderer for MoonBit `@pattern.PatternSnapshot`, `@score.Pattern`,
/// and `@song.Song` values. Live editing and real-time playback live exclusively in
/// `PatternScheduler` (`CompiledPlayback`).

///|
using @time {type Rational}

///|
using @pattern {type TimeSpan, type Controls, type QueryError}

///|
using @control {type Control, type ControlValue}

///|
using @transport {type Tempo, type Clock, type Reachable, type ClockStatus}

///|
const INT64_MAX : Int64 = 9_223_372_036_854_775_807L

///|
let zero_time : Rational = Rational::from_int(0)

///|
/// Music an offline renderer can play. Patterns loop, songs play once,
/// and `song.repeat()` repeats the whole arrangement.
trait Playable {
  fn playback(Self) -> PlaybackSnapshot
}

///|
/// A section may contain an authored phrase or a document with source origins.
trait SongContent {
  fn arrangement(@song.Song[Self], repeat~ : Bool) -> PlaybackSnapshot
}

///|
priv struct OccurrenceEntry {
  span : TimeSpan
  content : @pattern.PlaybackSource[@score.ScoreEvent]
  section : @pattern.Placement
}

///|
priv enum SongEnding {
  Repeats(Rational)
  Ends(Rational)
}

///|
priv struct SongMaterial {
  bpm : Double?
  ending : SongEnding
  entries : Array[OccurrenceEntry]
}

///|
priv enum Arrangement {
  Pattern(
    Array[
      (
        @pattern.Pat[@score.ScoreEvent],
        @pattern.PlaybackSource[@score.ScoreEvent],
      ),
    ],
  )
  Song(SongMaterial)
}

///|
/// A reusable view of the events an offline renderer will play.
pub struct PlaybackSnapshot {
  priv arrangement : Arrangement
}

///|
pub fn[M : Playable] PlaybackSnapshot::PlaybackSnapshot(
  music : M,
) -> PlaybackSnapshot {
  M::playback(music)
}

///|
pub impl[O] Playable for @pattern.PatternSnapshot[@score.ScoreEvent, O] with fn playback(
  self,
) {
  {
    arrangement: Pattern(self.entries().map(h => (h.pat(), h.for_renderer()))),
  }
}

///|
pub impl Playable for @score.Pattern with fn playback(self) {
  PlaybackSnapshot(self.snapshot())
}

///|
fn[C, O] song_snapshot(
  song : @song.Song[C],
  from : (C) -> @pattern.PatternSnapshot[@score.ScoreEvent, O],
  repeat : Bool,
) -> PlaybackSnapshot {
  let entries = song
    .entries_from(from)
    .map(e => {
      span: TimeSpan(e.start(), e.end_()),
      content: e.content().for_renderer(),
      section: e.placement(),
    })
  {
    arrangement: Song({
      bpm: song.bpm(),
      ending: if repeat {
        Repeats(song.duration())
      } else {
        Ends(song.duration())
      },
      entries,
    }),
  }
}

///|
pub impl[O] SongContent for @pattern.PatternSnapshot[@score.ScoreEvent, O] with fn arrangement(
  song,
  repeat~,
) {
  song_snapshot(song, p => p, repeat)
}

///|
pub impl SongContent for @score.Pattern with fn arrangement(song, repeat~) {
  song_snapshot(song, @score.Pattern::snapshot, repeat)
}

///|
pub impl[C : SongContent] Playable for @song.Song[C] with fn playback(self) {
  C::arrangement(self, repeat=false)
}

///|
pub impl[C : SongContent] Playable for @song.RepeatingSong[C] with fn playback(
  self,
) {
  C::arrangement(self.0, repeat=true)
}

///|
pub impl Playable for PlaybackSnapshot with fn playback(self) {
  self
}

///|
pub fn PlaybackSnapshot::bpm(self : PlaybackSnapshot) -> Double? {
  match self.arrangement {
    Pattern(_) => None
    Song(s) => s.bpm
  }
}

///|
pub fn PlaybackSnapshot::is_song(self : PlaybackSnapshot) -> Bool {
  self.arrangement is Song(_)
}

///|
pub fn PlaybackSnapshot::song_duration(self : PlaybackSnapshot) -> Rational? {
  match self.arrangement {
    Pattern(_) => None
    Song({ ending: Repeats(len) | Ends(len), .. }) => Some(len)
  }
}

///|
pub fn PlaybackSnapshot::finite_end(self : PlaybackSnapshot) -> Rational? {
  match self.arrangement {
    Song({ ending: Ends(end_), .. }) => Some(end_)
    _ => None
  }
}

///|
fn PlaybackSnapshot::period(self : PlaybackSnapshot) -> Rational? {
  match self.arrangement {
    Song({ ending: Repeats(period), .. }) => Some(period)
    _ => None
  }
}

///|
fn PlaybackSnapshot::can_loop_layers(self : PlaybackSnapshot) -> Bool {
  match self.arrangement {
    Pattern(layers) => layers.all(l => l.0.has_bounded_period())
    Song(_) => true
  }
}

///|
priv struct OfflineEvent {
  event : @pattern.Event[@score.ScoreEvent]
  controls : Controls
}

///|
fn query_source_into(
  source : @pattern.PlaybackSource[@score.ScoreEvent],
  arc : TimeSpan,
  onsets_only : Bool,
  at~ : @pattern.Placement = @pattern.Placement(),
  out : Array[OfflineEvent],
) -> Unit raise QueryError {
  let onsets = if onsets_only { Some(arc) } else { None }
  match source {
    Untracked(entry) =>
      entry.query_into(
        arc,
        at~,
        onsets?,
        item => { event: item.event(), controls: item.controls(), },
        out,
      )
    Tracked(entry) =>
      entry.query_into(
        arc,
        at~,
        onsets?,
        item => { event: item.event(), controls: item.controls(), },
        out,
      )
  }
}

///|
fn query_occurrences_into(
  entries : Array[OccurrenceEntry],
  arc : TimeSpan,
  offset : Rational,
  onsets_only : Bool,
  out : Array[OfflineEvent],
) -> Unit raise QueryError {
  let lap = @pattern.Placement(origin=offset)
  let song_arc = lap.to_local_time(arc)
  for entry in entries {
    guard entry.span.intersect(song_arc) is Some(clipped) else { continue }
    query_source_into(
      entry.content,
      entry.section.to_local_time(clipped),
      onsets_only,
      at=entry.section.then(lap),
      out,
    )
  }
}

///|
fn PlaybackSnapshot::query_into(
  self : PlaybackSnapshot,
  arc : TimeSpan,
  onsets_only : Bool,
  out : Array[OfflineEvent],
) -> Unit raise QueryError {
  let before = out.length()
  errdefer out.truncate(before)
  match self.arrangement {
    Pattern(entries) => {
      let clipped = if arc.begin < zero_time {
        TimeSpan(zero_time, arc.end_)
      } else {
        arc
      }
      guard clipped.begin < clipped.end_ else { return }
      for entry in entries {
        query_source_into(entry.1, clipped, onsets_only, out)
      }
    }
    Song({ ending: Ends(_), entries, .. }) =>
      query_occurrences_into(entries, arc, zero_time, onsets_only, out)
    Song({ ending: Repeats(duration), entries, .. }) => {
      let mut cursor = arc.begin
      while cursor < arc.end_ {
        guard cursor.checked_div(duration) is Some(q) &&
          duration.checked_mul(Rational(q.floor(), 1L)) is Some(offset) else {
          raise @pattern.TimeOverflow
        }
        let end_ = match offset.checked_add(duration) {
          Some(rep_end) if rep_end < arc.end_ => rep_end
          Some(_) => arc.end_
          None => raise @pattern.TimeOverflow
        }
        guard end_ > cursor else { raise @pattern.TimeOverflow }
        query_occurrences_into(
          entries,
          TimeSpan(cursor, end_),
          offset,
          onsets_only,
          out,
        )
        cursor = end_
      }
    }
  }
}

///|
pub fn PlaybackSnapshot::query(
  self : PlaybackSnapshot,
  arc : TimeSpan,
) -> Array[@pattern.Event[@score.ScoreEvent]] raise QueryError {
  let out : Array[OfflineEvent] = []
  self.query_into(arc, false, out)
  out.map(e => e.event)
}

///|
priv struct NoteOnControls {
  mut sound : @sound.Sound?
  mut controls : Controls
  mut samples_per_cycle : Double
  mut held : Bool
}

///|
fn NoteOnControls::value(self : NoteOnControls, key : Control) -> ControlValue {
  match (key, self.sound) {
    (Decay, _) if self.held => ControlValue(0.0)
    (Sustain, _) if self.held => ControlValue(1.0)
    (Note, Some(Note(_, pitch~) | Play(_, pitch~))) => ControlValue(pitch)
    (SampleNumber, Some(Play(sample, ..))) =>
      ControlValue(sample.number().to_double())
    (LoopCycles, _) => {
      let cycles = self.controls.value(LoopCycles)
      if cycles.is_absent() {
        cycles
      } else {
        ControlValue(cycles.unwrap_or(0.0) * self.samples_per_cycle)
      }
    }
    _ => self.controls.value(key)
  }
}

///|
priv struct OfflineSignals {
  controls : Controls
  traces : Map[Control, @pattern.ControlTrace]
  values : Map[Control, ControlValue]
}

///|
fn OfflineSignals::source(
  self : OfflineSignals,
) -> @moondsp.FollowSource[Control] {
  @moondsp.FollowSource::bind(
    self,
    tracks=(s, key) => {
      guard key.follows() && s.controls.trace(key) is Some(trace) else {
        return false
      }
      s.traces[key] = trace
      true
    },
    sample=(s, key) => s.values[key],
  )
}

///|
priv enum ReleaseSchedule {
  Fixed(Int64)
  Musical(Int64, Reachable)
  Scaled(Int64, Reachable, Reachable, Double)
}

///|
fn ReleaseSchedule::end_sample(self : ReleaseSchedule) -> Int64 {
  match self {
    Fixed(s) | Musical(s, _) | Scaled(s, _, _, _) => s
  }
}

///|
fn scaled_gate_end(start : Int64, raw_end : Int64, ratio : Double) -> Int64 {
  let duration = raw_end - start
  guard duration > 0L else { return start }
  let scaled = (duration.to_double() * ratio).round().to_int64()
  start + scaled.max(0L).min(duration)
}

///|
fn ReleaseSchedule::retime(
  self : ReleaseSchedule,
  clock : Clock,
) -> ReleaseSchedule {
  match self {
    Fixed(_) => self
    Musical(_, end_) => Musical(clock.sample_at(end_), end_)
    Scaled(_, begin, end_, ratio) => {
      let start = clock.sample_at(begin)
      Scaled(
        scaled_gate_end(start, clock.sample_at(end_), ratio),
        begin,
        end_,
        ratio,
      )
    }
  }
}

///|
priv struct ActiveOfflineNote {
  instrument : Int32
  handle : @moondsp.VoiceHandle
  mut release : ReleaseSchedule
}

///|
priv struct OfflineAttack {
  source : OfflineEvent
  sample : Int64
  instrument : Int32
  held : Bool
  release : ReleaseSchedule
}

///|
#derive(Debug)
pub suberror OfflineRenderError {
  TimeOverflow
  Sample(SampleError)
}

///|
pub extend OfflineRenderError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn OfflineRenderError::message(self : OfflineRenderError) -> String {
  match self {
    TimeOverflow => "a musical time could not be represented"
    Sample(problem) => problem.message()
  }
}

///|
pub impl Show for OfflineRenderError with fn output(self, logger) {
  logger.write_string(self.message())
}

///|
/// One-shot offline renderer for MoonBit patterns and songs.
pub struct OfflineRenderer {
  priv clock : Clock
  priv sample_rate : @transport.SampleRate
  priv block_frames : @transport.BlockFrames
  priv ctx : @moondsp.DspContext
  priv mix : Mixer
  priv owner : VoicePools
  priv route : (@sound.Sound) -> PoolId
  priv require_sample : ((@sound.Sample) -> Unit raise SampleError)?
  priv mut snapshot : PlaybackSnapshot?
  priv mut rejected_notes : Int32
  priv carried : Array[OfflineEvent]
  priv query_events : Array[OfflineEvent]
  priv attacks : Array[OfflineAttack]
  priv active_notes : Array[ActiveOfflineNote]
  priv following : FixedArray[
    FixedArray[(@moondsp.VoiceHandle, OfflineSignals)?],
  ]
  priv note_on_controls : NoteOnControls
}

///|
pub fn OfflineRenderer::OfflineRenderer(
  tempo~ : Tempo,
  ctx~ : @moondsp.DspContext,
  pools~ : VoicePools,
  route~ : (@sound.Sound) -> PoolId,
  require_sample? : (@sound.Sample) -> Unit raise SampleError,
  duck_trigger? : PoolId,
) -> OfflineRenderer raise SetupError {
  let (sample_rate, block_frames) = transport_format(ctx)
  let owner = pools
  let pool_list = owner.pools.copy()
  let duck_trigger_pool = duck_trigger.map(id => {
    guard physical_equal(id.owner, owner) else {
      raise SetupError::InvalidDuckTrigger
    }
    id.index
  })
  {
    clock: Clock::at_start(tempo, sample_rate),
    sample_rate,
    block_frames,
    ctx,
    mix: Mixer(ctx, pool_list, duck_trigger_pool),
    owner,
    route,
    require_sample,
    snapshot: None,
    rejected_notes: 0,
    carried: Array(capacity=256),
    query_events: Array(capacity=256),
    attacks: Array(capacity=256),
    active_notes: Array(capacity=64),
    following: FixedArray::makei(pool_list.length(), i => {
      FixedArray::make(pool_list[i].max_voices(), None)
    }),
    note_on_controls: {
      sound: None,
      controls: Controls::fixed(@pattern.ControlMap::empty()),
      samples_per_cycle: 0.0,
      held: false,
    },
  }
}

///|
pub fn OfflineRenderer::sample_counter(self : OfflineRenderer) -> Int64 {
  self.clock.sample()
}

///|
pub fn OfflineRenderer::bpm(self : OfflineRenderer) -> Double {
  self.clock.tempo().bpm()
}

///|
pub fn OfflineRenderer::active_note_count(self : OfflineRenderer) -> Int32 {
  self.active_notes.length()
}

///|
pub fn OfflineRenderer::rejected_note_count(self : OfflineRenderer) -> Int32 {
  self.rejected_notes
}

///|
fn OfflineRenderer::clear_voices(self : OfflineRenderer) -> Unit {
  self.mix.silence()
  for slots in self.following {
    slots.fill(None)
  }
  self.active_notes.clear()
  self.carried.clear()
  self.query_events.clear()
}

///|
pub fn OfflineRenderer::reset_transport(self : OfflineRenderer) -> Unit {
  self.clear_voices()
  self.clock.reset()
  self.snapshot = None
  self.rejected_notes = 0
}

///|
fn OfflineRenderer::check_timing(
  self : OfflineRenderer,
  snapshot : PlaybackSnapshot,
  tempo : Tempo,
) -> Unit raise FitError {
  if snapshot.period() is Some(duration) &&
    duration < self.clock.block_span(self.block_frames, tempo~) {
    raise RepeatShorterThanBlock
  }
  if snapshot.finite_end() is Some(end_) && @transport.reachable(end_) is None {
    raise SongEndOutOfRange
  }
}

///|
pub fn OfflineRenderer::set_tempo(
  self : OfflineRenderer,
  tempo : Tempo,
) -> Unit raise FitError {
  if self.snapshot is Some(snap) {
    self.check_timing(snap, tempo)
  }
  self.clock.set_tempo(tempo)
  for note in self.active_notes {
    note.release = note.release.retime(self.clock)
  }
}

///|
pub fn[M : Playable] OfflineRenderer::play(
  self : OfflineRenderer,
  music : M,
  tempo? : Tempo,
) -> Unit raise FitError {
  let snapshot = PlaybackSnapshot(music)
  let resolved_tempo = match (tempo, snapshot.bpm()) {
    (Some(t), _) => t
    (None, Some(bpm)) => Tempo(bpm) catch { _ => raise InvalidTempo(bpm) }
    (None, None) => self.clock.tempo()
  }
  guard snapshot.can_loop_layers() else { raise InvalidLoopPeriod }
  self.check_timing(snapshot, resolved_tempo)
  self.reset_transport()
  self.clock.set_tempo(resolved_tempo)
  self.snapshot = Some(snapshot)
}

///|
pub impl @cuts.Performance for OfflineRenderer with fn finish_score(self) {
  self.snapshot = None
  self.carried.clear()
}

///|
#internal(offline_rendering)
pub fn OfflineRenderer::begin_recording(
  self : OfflineRenderer,
  snapshot : PlaybackSnapshot,
  tempo~ : Tempo,
) -> Unit raise FitError {
  if snapshot.period() is Some(period) &&
    period < self.clock.block_span(try! @transport.BlockFrames(1), tempo~) {
    raise RepeatShorterThanFrame
  }
  self.reset_transport()
  self.clock.set_tempo(tempo)
  self.snapshot = Some(snapshot)
}

///|
fn OfflineRenderer::is_finished(self : OfflineRenderer) -> Bool {
  guard self.snapshot is Some(snap) else { return true }
  snap.finite_end() is Some(end_) &&
  @transport.reachable(end_) is Some(r) &&
  self.clock.has_reached(r)
}

///|
fn sort_offline_events(events : Array[OfflineEvent]) -> Unit {
  events
  .mut_view()
  .stable_sort_by((a, b) => {
    match (a.event.whole, b.event.whole) {
      (Some(wa), Some(wb)) => wa.begin.compare(wb.begin)
      (None, Some(_)) => 1
      (Some(_), None) => -1
      (None, None) => 0
    }
  })
}

///|
fn resolve_held_seconds(
  controls : Controls,
  pool : @moondsp.VoicePool[Control],
) -> (Bool, Double)? {
  let hold_val = controls.value(Hold)
  guard !hold_val.is_absent() && pool_supports_hold(pool) else {
    return Some((false, 0.0))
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
  guard Control::Attack.admits(attack) && Control::Hold.admits(hold) else {
    return None
  }
  Some((true, attack + hold))
}

///|
fn OfflineRenderer::schedule_attacks(
  self : OfflineRenderer,
  sample_end : Int64,
) -> (Int32, Int32)? {
  let events = self.query_events
  sort_offline_events(events)
  let mut carry_from = events.length()
  let mut rejected = 0
  for i, source in events {
    let whole = source.event.whole.unwrap()
    guard @transport.reachable(whole.begin) is Some(begin) else { return None }
    let sample = if i < self.carried.length() {
      self.clock.sample()
    } else {
      self.clock.sample_at(begin)
    }
    if sample == sample_end {
      carry_from = i
      break
    }
    let controls = source.controls
    let ratio = controls.value(GateRatio).unwrap_or(1.0)
    let scaled_ratio = if ratio == 0.0 {
      if controls.value(Hold).is_absent() {
        continue
      } else {
        1.0
      }
    } else if ratio > 0.0 && ratio <= 1.0 {
      ratio
    } else {
      rejected += 1
      continue
    }
    let sound = source.event.value.sound
    if sound is (Note(_, pitch~) | Play(_, pitch~)) && !pitch.is_finite() {
      rejected += 1
      continue
    }
    let id = (self.route)(sound)
    guard physical_equal(id.owner, self.owner) &&
      self.mix.pools.get(id.index) is Some(pool) &&
      resolve_held_seconds(controls, pool) is Some((held, hold_seconds)) else {
      rejected += 1
      continue
    }
    let release = if held {
      let samples = physical_samples(hold_seconds, self.sample_rate.hz())
      guard sample <= INT64_MAX - samples else { return None }
      ReleaseSchedule::Fixed(sample + samples)
    } else {
      guard @transport.reachable(whole.end_) is Some(end_) else { return None }
      let raw_end = self.clock.sample_at(end_)
      if scaled_ratio < 1.0 {
        Scaled(
          scaled_gate_end(sample, raw_end, scaled_ratio),
          begin,
          end_,
          scaled_ratio,
        )
      } else {
        Musical(raw_end, end_)
      }
    }
    self.attacks.push({ source, sample, instrument: id.index, held, release, })
  }
  Some((rejected, carry_from))
}

///|
fn OfflineRenderer::expire_notes_at(
  self : OfflineRenderer,
  sample : Int64,
) -> Unit {
  let mut i = 0
  while i < self.active_notes.length() {
    let note = self.active_notes[i]
    if note.release.end_sample() <= sample {
      ignore(self.mix.pools[note.instrument].note_off(note.handle))
      let last = self.active_notes.length() - 1
      if i != last {
        self.active_notes[i] = self.active_notes[last]
      }
      ignore(self.active_notes.pop())
    } else {
      i += 1
    }
  }
}

///|
fn OfflineRenderer::next_note_end(
  self : OfflineRenderer,
  limit : Int64,
) -> Int64 {
  for note in self.active_notes; best = limit {
    continue best.min(note.release.end_sample())
  } nobreak {
    best
  }
}

///|
fn OfflineRenderer::sample_followers(
  self : OfflineRenderer,
  time : Rational,
) -> Unit raise QueryError {
  for i, pool in self.mix.pools {
    let slots = self.following[i]
    for j, slot in slots {
      guard slot is Some((handle, signals)) else { continue }
      guard pool.followed_key(handle, 0) is Some(_) else {
        slots[j] = None
        continue
      }
      for key, trace in signals.traces {
        signals.values[key] = trace.value_at(time)
      }
    }
  }
  for pool in self.mix.pools {
    pool.update_follows(time.num, time.den)
  }
}

///|
fn OfflineRenderer::start_note(
  self : OfflineRenderer,
  note : OfflineAttack,
) -> Unit {
  let pool = self.mix.pools[note.instrument]
  let c = self.note_on_controls
  c.sound = Some(note.source.event.value.sound)
  c.controls = note.source.controls
  c.samples_per_cycle = samples_per_cycle(
    self.clock.tempo().bpm(),
    self.ctx.sample_rate().hz(),
  )
  c.held = note.held
  let signals : OfflineSignals = {
    controls: c.controls,
    traces: Map([]),
    values: Map([]),
  }
  guard pool.note_following(c, value=NoteOnControls::value, signals=_ => {
      signals.source()
    })
    is Started(handle) else {
    self.rejected_notes += 1
    return
  }
  if self.mix.is_trigger(note.instrument) {
    self.mix.duck_envelope.trigger()
  }
  let slot = handle.slot()
  let mut replaced = false
  for i in 0..<self.active_notes.length() {
    let existing = self.active_notes[i]
    if existing.instrument == note.instrument && existing.handle.slot() == slot {
      self.active_notes[i] = {
        instrument: note.instrument,
        handle,
        release: note.release,
      }
      replaced = true
      break
    }
  }
  if !replaced {
    self.active_notes.push({
      instrument: note.instrument,
      handle,
      release: note.release,
    })
  }
  self.following[note.instrument][handle.slot()] = if signals.traces.is_empty() {
    None
  } else {
    Some((handle, signals))
  }
}

///|
fn OfflineRenderer::render_until(
  self : OfflineRenderer,
  cursor : Int64,
  stop : Int64,
  sample_begin : Int64,
  update : (Int64, Rational)?,
  output : @moondsp.MutStereoView,
  reverb_send : @moondsp.MutStereoView,
  delay_send : @moondsp.MutStereoView,
) -> Int64 raise QueryError {
  let mut cursor = cursor
  self.expire_notes_at(cursor)
  while cursor < stop {
    let limit = match update {
      Some((at, _)) if at > cursor => stop.min(at)
      _ => stop
    }
    let next = self.next_note_end(limit)
    let count = (next - cursor).to_int()
    let offset = (cursor - sample_begin).to_int()
    self.mix.render_pools_slice(offset, count, output, reverb_send, delay_send)
    cursor = next
    self.expire_notes_at(cursor)
    if update is Some((at, time)) && cursor == at {
      self.sample_followers(time)
    }
  }
  cursor
}

///|
fn OfflineRenderer::render_active_block(
  self : OfflineRenderer,
  size : Int32,
  sample_begin : Int64,
  sample_end : Int64,
  arc : TimeSpan,
  output : @moondsp.MutStereoView,
  reverb_send : @moondsp.MutStereoView,
  delay_send : @moondsp.MutStereoView,
) -> ClockStatus raise QueryError {
  self.expire_notes_at(sample_begin)
  let offset = control_offset(sample_begin, self.ctx.block_size())
  let update = if offset == 0 {
    self.sample_followers(arc.begin)
    None
  } else if offset < size {
    guard self.clock.block_end(try! @transport.BlockFrames(offset))
      is Some(time) else {
      return Exhausted
    }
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
  self.clock.advance(size.reinterpret_as_uint())
}

///|
pub fn OfflineRenderer::render(
  self : OfflineRenderer,
  output~ : @moondsp.MutStereoView,
  reverb_send~ : @moondsp.MutStereoView = @moondsp.MutStereoView::empty(),
  delay_send~ : @moondsp.MutStereoView = @moondsp.MutStereoView::empty(),
) -> ClockStatus raise OfflineRenderError {
  let mix = self.mix
  let size = output.length().min(self.ctx.block_size())
  mix.clear(output, reverb_send, delay_send)
  guard size > 0 else { return Completed }
  if self.carried.is_empty() &&
    self.is_finished() &&
    self.active_notes.is_empty() &&
    !mix.has_followers() {
    mix.render_pools_slice(0, size, output, reverb_send, delay_send)
  } else {
    fn abort_block() -> Unit {
      mix.clear(output, reverb_send, delay_send)
      self.clear_voices()
    }

    let window = try! @transport.BlockFrames(size)
    guard self.clock.block_end(window) is Some(end_) else {
      self.clear_voices()
      return Exhausted
    }
    let sample_begin = self.clock.sample()
    let sample_end = sample_begin + size.to_int64()
    let arc = TimeSpan(self.clock.position(), end_)
    defer self.query_events.clear()
    defer self.attacks.clear()
    for source in self.carried {
      self.query_events.push(source)
    }
    if self.snapshot is Some(snap) && !self.is_finished() {
      snap.query_into(arc, true, self.query_events) catch {
        TimeOverflow => {
          abort_block()
          raise TimeOverflow
        }
      }
    }
    guard self.schedule_attacks(sample_end) is Some((rejected, carry_from)) else {
      abort_block()
      return Exhausted
    }
    if self.require_sample is Some(check) {
      for note in self.attacks {
        if note.source.event.value.sound is Play(waveform, ..) {
          check(waveform) catch {
            error => raise Sample(error)
          }
        }
      }
    }
    let status = self.render_active_block(
      size, sample_begin, sample_end, arc, output, reverb_send, delay_send,
    ) catch {
      TimeOverflow => {
        abort_block()
        raise TimeOverflow
      }
    }
    if status is Exhausted {
      abort_block()
      return Exhausted
    }
    self.rejected_notes += rejected
    self.carried.clear()
    for i in carry_from..<self.query_events.length() {
      self.carried.push(self.query_events[i])
    }
  }
  mix.finish(size, output, reverb_send, delay_send)
  Completed
}
