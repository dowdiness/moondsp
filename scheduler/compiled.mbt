///|
/// The largest frame, which no clock reaches.
const NEVER : Int64 = 0x7FFF_FFFF_FFFF_FFFFL

///|
let controls : ReadOnlyArray[@control.Control] = @control.Control::all()

///|
priv struct CompiledPlayback {
  /// The sounds of the score that plays, by their numbers. After them are those that only
  /// ring out.
  mut pools : FixedArray[Pool]
  session : @session.Session
  control_reader : @read.ControlReader
  follow_feed : FollowFeed
  effect_reader : @read.EffectReader
  /// The notes that start in a block, and before it those that are carried into it.
  mut rows : FixedArray[NoteRow]
  run : @read.Performance
  mut stop : Int64
  /// The frame from which on no note starts, whatever the score has there.
  mut until : Int64
  mut catalog : @palette.Catalog
  /// The entry of the store for each sample of the catalog.
  mut entries : ReadOnlyArray[Int32]
  mut carried : Int32
  mut observer : ((Int64, Onset) -> Unit)?
}

///|
fn CompiledPlayback::CompiledPlayback(
  clock : @transport.Clock,
  frames : @meter.BlockFrames,
) -> CompiledPlayback {
  let control_reader = @read.control_reader()
  let session = @session.create(clock.grid(), frames)
  let rows = FixedArray::make(1, NoteRow(controls.length()))
  {
    pools: [],
    session,
    control_reader,
    follow_feed: {
      controls: @read.Controls(),
      row: rows[0],
      sample: 0L,
      report: None,
    },
    effect_reader: @read.effect_reader(control_reader),
    rows,
    run: @session.run(session),
    stop: @read.OPEN_END,
    until: NEVER,
    catalog: @palette.Catalog::standard(),
    entries: [],
    carried: 0,
    observer: None,
  }
}

///|
/// Play with `pools`, the sounds of the score first, by their numbers. Rows go from one to
/// the other, so each has room for the sound with the most controls.
fn CompiledPlayback::set_pools(
  self : CompiledPlayback,
  pools : FixedArray[Pool],
) -> Unit {
  self.pools = pools
  // Never less than before: a note that sounds can have more than its sound has now.
  let slots = pools
    .iter()
    .fold(init=self.rows[0].serials.length(), (most, pool) => {
      most.max(pool.layout.schema.length())
    })
  self.follow_feed.controls = @read.Controls(slots~)
  for row in self.rows {
    row.fit(slots)
  }
  for pool in pools {
    for row in pool.notes {
      row.fit(slots)
    }
  }
}

///|
fn CompiledPlayback::reset(self : CompiledPlayback) -> Unit {
  @session.detach(self.session)
  self.stop = @read.OPEN_END
  self.until = NEVER
  self.carried = 0
  for row in self.rows {
    @read.retire(row.binding)
  }
  for pool in self.pools {
    for row in pool.notes {
      @read.retire(row.binding)
      row.note.is_held = false
    }
  }
}

///|
/// Make room for the notes of a score that is taken, in the pools that it has by now. Only
/// this allocates, and only for a score larger than each before it.
fn CompiledPlayback::make_room(
  self : CompiledPlayback,
  program : @read.Program,
) -> Unit {
  @read.make_room(self.run, program)
  let { rows, .. } = self
  let most = @read.most_notes(program)
  if most > rows.length() {
    let slots = rows[0].serials.length()
    self.rows = FixedArray::makei(most, i => {
      if i < rows.length() {
        rows[i]
      } else {
        NoteRow(slots)
      }
    })
  }
  let depth = @read.depth(program)
  for row in self.rows {
    row.onset.fit(depth)
  }
  for pool in self.pools {
    for row in pool.notes {
      row.onset.fit(depth)
    }
  }
}

///|
fn CompiledPlayback::install(
  self : CompiledPlayback,
  stop : Int64,
  catalog : @palette.Catalog,
) -> Unit {
  self.stop = stop
  self.catalog = catalog
}

///|
/// Start no more notes, also none that was rounded to this frame. Those that sound keep
/// their bindings and their gates.
fn CompiledPlayback::finish_score(self : CompiledPlayback) -> Unit {
  @session.detach(self.session)
  for i in 0..<self.carried {
    let row = self.rows[i]
    @read.retire(row.binding)
  }
  self.carried = 0
}

///|
fn CompiledPlayback::has_pool(self : CompiledPlayback, pool : Pool) -> Bool {
  for each in self.pools {
    if physical_equal(each, pool) {
      return true
    }
  }
  false
}

///|
fn CompiledPlayback::required_block_reads(
  self : CompiledPlayback,
  program : @read.Program,
  pools : FixedArray[Pool],
) -> Int64 noraise {
  // Those that only ring out get no more notes.
  for pool in self.pools {
    @read.reserve_future(pool.reservation, 0)
  }
  for i, pool in pools {
    @read.reserve_future(
      pool.reservation,
      @read.most_follower_reads(program, i),
    )
  }
  for pool in self.pools {
    for note in pool.notes {
      @read.reserve_follower(pool.reservation, note.binding)
    }
  }
  for i in 0..<self.carried {
    let row = self.rows[i]
    @read.reserve_follower(self.pools[row.pool].reservation, row.binding)
  }
  let mut sum = @read.onset_reads(program).to_int64()
  for pool in self.pools {
    sum += @read.reserved_reads(pool.reservation)
  }
  for pool in pools {
    if !self.has_pool(pool) {
      sum += @read.reserved_reads(pool.reservation)
    }
  }
  sum
}

///|
/// The same for a score that starts anew with these sounds.
fn first_block_reads(
  program : @read.Program,
  specs : ReadOnlyArray[PoolSpec],
) -> Int64 {
  let mut sum = @read.onset_reads(program).to_int64()
  for i, spec in specs {
    sum += spec.voices.to_int64() *
      @read.most_follower_reads(program, i).to_int64()
  }
  sum
}

///|
/// Count readers by image identity. The accepted score itself belongs to
/// the Player even while Ready or Ended. Query scratch owns no image between blocks.
pub fn reader_count(input : PlayableScore) -> Int32 {
  let material = input.source
  let c = @session.owner(material).compiled
  let mut count = 0
  for pool in c.pools {
    for row in pool.notes {
      if @read.retains(row.binding, @session.program(material)) {
        count += 1
      }
    }
  }
  for i in 0..<c.carried {
    if @read.retains(c.rows[i].binding, @session.program(material)) {
      count += 1
    }
  }
  count
}

///|
/// Dispatch-time sample slice bounds (`[0, 1]`) and resolved signed playback
/// rate (waveform frames per output frame).
#valtype
pub struct SampleSlice {
  start : @control.ControlValue
  end : @control.ControlValue
  rate : @control.ControlValue
}

///|
/// Dispatch-time playback snapshot captured for a single tracked onset.
/// Passed by value (`#valtype`) with zero heap allocation on the audio thread.
#valtype
pub struct OnsetPlayback {
  duration_samples : Int64
  gain : @control.ControlValue
  pan : @control.ControlValue
  priv has_slice : Bool
  priv slice_data : SampleSlice
}

///|
/// Empty playback snapshot (zero duration, absent controls, no sample slice).
pub fn OnsetPlayback::empty() -> OnsetPlayback {
  let absent = @control.ControlValue::absent()
  {
    duration_samples: 0L,
    gain: absent,
    pan: absent,
    has_slice: false,
    slice_data: { start: absent, end: absent, rate: absent, },
  }
}

///|
/// Sample slice bounds and resolved signed playback rate for sample onsets,
/// or `None` for the sounds of instruments.
pub fn OnsetPlayback::slice(self : OnsetPlayback) -> SampleSlice? {
  if self.has_slice {
    Some(self.slice_data)
  } else {
    None
  }
}

///|
/// A borrowed observation. Only scalar identities are copied from the query.
struct Onset {
  mut epoch : Int64
  mut atom : Int64
  mut frame : Int64
  mut position : Double
  mut part_index : Int32?
  mut repetition : Int64
  mut sound : @palette.Sound
  mut pitch : Double
  mut duration_samples : Int64
  mut gain : @control.ControlValue
  mut pan : @control.ControlValue
  mut slice_start : @control.ControlValue
  mut slice_end : @control.ControlValue
  mut slice_rate : @control.ControlValue
  mut count : Int32
  /// Room for as many `let`s as the score has inside one another.
  mut bindings : FixedArray[Int64]
}

///|
fn Onset::Onset() -> Onset {
  let absent = @control.ControlValue::absent()
  {
    epoch: 0L,
    atom: 0L,
    frame: 0L,
    position: 0.0,
    part_index: None,
    repetition: 0L,
    sound: @palette.default_sound,
    pitch: @double.not_a_number,
    duration_samples: 0L,
    gain: absent,
    pan: absent,
    slice_start: absent,
    slice_end: absent,
    slice_rate: absent,
    count: 0,
    bindings: [],
  }
}

///|
/// Make room for the `let`s around a note in a score that is so deep. Keeps those of a note
/// that sounds.
fn Onset::fit(self : Onset, depth : Int32) -> Unit {
  let { bindings, .. } = self
  guard bindings.length() < 3 * depth else { return }
  self.bindings = FixedArray::makei(3 * depth, i => {
    if i < bindings.length() {
      bindings[i]
    } else {
      0L
    }
  })
}

///|
pub fn Onset::epoch(self : Onset) -> Int64 {
  self.epoch
}

///|
pub fn Onset::atom(self : Onset) -> Int64 {
  self.atom
}

///|
pub fn Onset::frame(self : Onset) -> Int64 {
  self.frame
}

///|
pub fn Onset::source_start(self : Onset) -> Double {
  self.position
}

///|
/// Zero-based index of its part in `ScoreInfo::outline()`, or `None` for a pattern, which
/// has no parts.
pub fn Onset::part_index(self : Onset) -> Int32? {
  self.part_index
}

///|
/// One-based repetition number for song parts, or `0` for a standalone pattern.
pub fn Onset::repetition(self : Onset) -> Int64 {
  self.repetition
}

///|
/// Number of enclosing `let` definitions captured for this onset (outer-to-inner).
pub fn Onset::definition_count(self : Onset) -> Int32 {
  self.count
}

///|
/// Serial of what the body of the score writes to start this note: the
/// outermost reference, or the note's own atom outside every `let`.
pub fn Onset::outermost_serial(self : Onset) -> Int64 {
  if self.count > 0 {
    self.bindings[0]
  } else {
    self.atom
  }
}

///|
/// Serial of the `index`-th enclosing `let` definition (outer-to-inner).
pub fn Onset::definition_serial(self : Onset, index : Int32) -> Int64 {
  self.bindings[index * 3 + 2]
}

///|
/// The pitch it plays, a MIDI note number.
pub fn Onset::pitch(self : Onset) -> Double {
  self.pitch
}

///|
/// Borrowed from the catalog, so reading it allocates nothing.
pub fn Onset::sound(self : Onset) -> @palette.Sound {
  self.sound
}

///|
/// Dispatch-time playback snapshot (gate duration, onset gain/pan, and sample
/// slice bounds + signed playback rate).
pub fn Onset::playback(self : Onset) -> OnsetPlayback {
  {
    duration_samples: self.duration_samples,
    gain: self.gain,
    pan: self.pan,
    has_slice: self.sound.kind is Sample,
    slice_data: {
      start: self.slice_start,
      end: self.slice_end,
      rate: self.slice_rate,
    },
  }
}

///|
pub fn Onset::write_binding_serials(
  self : Onset,
  out : Array[Double],
  offset : Int32,
  limit : Int32,
) -> Int32 {
  guard self.count >= 0 &&
    self.count <= limit &&
    offset >= 0 &&
    offset <= out.length() - 3 * self.count else {
    return -1
  }
  for i in 0..<(3 * self.count) {
    let serial = self.bindings[i]
    if serial > 9007199254740991L {
      return -1
    }
    out[offset + i] = serial.to_double()
  }
  self.count
}

///|
pub fn PatternScheduler::observe_dispatch(
  self : PatternScheduler,
  observer : ((Int64, Onset) -> Unit)?,
) -> Unit {
  self.compiled.observer = observer
}

///|
/// Report to `observer` what each sounding voice adds to the mix: where the
/// slice starts in the block being rendered, the onset that started the voice,
/// and the slice. The offset is not a transport position because the clock
/// stands still while a finished score rings out.
pub fn PatternScheduler::observe_voices(
  self : PatternScheduler,
  observer : ((Int32, Onset, @moondsp.VoiceSlice) -> Unit)?,
) -> Unit {
  self.voice_tap = observer.map(report => {
    (@moondsp.VoiceSlice(self.ctx), report)
  })
  self.tap_voices()
}

///|
fn PatternScheduler::tap_voices(self : PatternScheduler) -> Unit {
  for pool in self.compiled.pools {
    let { voices, notes, .. } = pool
    voices.observe_voices(
      self.voice_tap.map(tap => {
        let (slice, report) = tap
        (
          slice,
          slice => report(self.mix.offset, notes[slice.slot].onset, slice),
        )
      }),
    )
  }
}

///|
priv struct NoteRow {
  onset : Onset
  note : HeldNote
  binding : @read.Follower
  /// Onset control snapshot indexed by `@control.Control`.
  mut controls : @read.Controls
  /// Cached signal serial per schema slot, populated at onset when observing.
  mut serials : FixedArray[Int64]
  mut pool : Int32
  /// The effect that it plays into, if that is not the mix.
  mut plays_into : Effect?
  mut handle : @moondsp.VoiceHandle
  mut observing : Bool
}

///|
fn NoteRow::NoteRow(max_slots : Int32) -> NoteRow {
  {
    onset: Onset(),
    note: HeldNote(),
    binding: @read.follower(),
    controls: @read.Controls(slots=max_slots),
    serials: FixedArray::make(max_slots, 0L),
    pool: 0,
    plays_into: None,
    handle: @moondsp.VoiceHandle::from_parts(slot=0, generation=0),
    observing: false,
  }
}

///|
/// Make room for so many controls. Keeps the signals of a note that sounds. No note waits
/// to be started, so what it is to start with need not be kept.
fn NoteRow::fit(self : NoteRow, slots : Int32) -> Unit {
  let { serials, .. } = self
  guard serials.length() < slots else { return }
  self.controls = @read.Controls(slots~)
  self.serials = FixedArray::makei(slots, i => {
    if i < serials.length() {
      serials[i]
    } else {
      0L
    }
  })
}

///|
fn NoteRow::value(
  self : NoteRow,
  key : @control.Control,
) -> @control.ControlValue {
  self.controls[key]
}

///|
fn NoteRow::cache_serials(self : NoteRow) -> Unit {
  for slot in 0..<self.controls.schema().length() {
    self.serials[slot] = 0L
  }
  @read.copy_signals(self.binding, self.serials)
}

///|
fn NoteRow::follows(self : NoteRow, key : @control.Control) -> Bool {
  @read.follows(self.binding, key)
}

///|
/// Reusable feed for steady-state follow pushes (both live and observing).
/// Filled once per active voice by `Controls::read_follow`, then read in
/// O(1) by `VoicePool::push_follows` with zero score-image access.
priv struct FollowFeed {
  mut controls : @read.Controls
  mut row : NoteRow
  mut sample : Int64
  mut report : ((Int64, Int64, Int64, Double, Double) -> Unit)?
}

///|
fn FollowFeed::value(
  self : FollowFeed,
  key : @control.Control,
) -> @control.ControlValue {
  let value = self.controls[key]
  if !value.is_absent() &&
    self.report is Some(report) &&
    self.controls.schema().slot(key) is Some(slot) {
    let serial = self.row.serials[slot]
    if serial > 0L {
      report(
        self.sample,
        self.row.onset.epoch,
        serial,
        self.controls.time(),
        value.unwrap_or(0.0),
      )
    }
  }
  value
}

///|
/// The realtime path observes already compiled bindings.
/// Passes `(sample, epoch, serial, material, value)` unboxed for zero-allocation observation.
pub fn PatternScheduler::observe_signals(
  self : PatternScheduler,
  observer : ((Int64, Int64, Int64, Double, Double) -> Unit)?,
) -> Unit {
  self.signal_observer = observer
  if observer is None {
    self.compiled.follow_feed.report = None
    for pool in self.compiled.pools {
      for row in pool.notes {
        row.observing = false
      }
    }
  }
}
