///|
let controls : ReadOnlyArray[@control.Control] = @control.Control::all()

///|
#valtype
priv struct PoolDefaults {
  gain : @control.ControlValue
  pan : @control.ControlValue
  begin : @control.ControlValue
  end : @control.ControlValue
  speed : @control.ControlValue
}

///|
fn pool_default(
  pool : @moondsp.VoicePool[@control.Control],
  key : @control.Control,
) -> @control.ControlValue {
  match pool.default_value(key) {
    Some(v) => @control.ControlValue(v)
    None => @control.ControlValue::absent()
  }
}

///|
/// Immutable per-pool schema and follow configuration owned by `CompiledPlayback`.
priv struct PoolLayout {
  schema : @read.ParamSchema
  keys : ReadOnlyArray[@control.Control]
  /// `keys` without `Duck`, for the notes that turn the others down.
  trigger_keys : ReadOnlyArray[@control.Control]
  defaults : PoolDefaults
  takes_shape : Bool
}

///|
priv struct CompiledPlayback {
  layouts : FixedArray[PoolLayout]
  session : @session.Session
  bus : @read.BusReader
  cursor : @read.ControlCursor
  live_feed : LiveFollowFeed
  obs_feed : ObservingFollowFeed
  place_reader : @read.PlaceReader
  rows : FixedArray[NoteRow]
  voices : FixedArray[FixedArray[NoteRow]]
  reservations : FixedArray[@read.Reservation]
  run : @read.Performance
  mut stop : Int64
  mut catalog : @sound.Catalog
  mut carried : Int32
  mut observer : ((Int64, Onset) -> Unit)?
}

///|
fn CompiledPlayback::CompiledPlayback(
  pools : Array[@moondsp.VoicePool[@control.Control]],
  takes_shape : ReadOnlyArray[Bool],
  clock : @transport.Clock,
  frames : @transport.BlockFrames,
) -> CompiledPlayback {
  let mut max_slots = controls.length()
  let layouts = FixedArray::makei(pools.length(), i => {
    let pool = pools[i]
    let selected = [
      for k in pool.bound_keys() if k.follows() && pool.control(k) is Some(_) =>
        k
    ]
    let keys = ReadOnlyArray::from_array(selected)
    let trigger_keys = ReadOnlyArray::from_array(
      [
        for k in selected if !(k is Duck) => k
      ],
    )
    let params : Array[@control.Control] = []
    for k in pool.bound_keys() {
      if k.is_instrument_param() && !params.contains(k) {
        params.push(k)
      }
    }
    for k in pool.body_keys() {
      if k.is_instrument_param() && !params.contains(k) {
        params.push(k)
      }
    }
    let schema = @read.param_schema(ReadOnlyArray::from_array(params))
    if @read.schema_slot_count(schema) > max_slots {
      max_slots = @read.schema_slot_count(schema)
    }
    let defaults : PoolDefaults = {
      gain: pool_default(pool, Gain),
      pan: pool_default(pool, Pan),
      begin: pool_default(pool, Begin),
      end: pool_default(pool, End),
      speed: pool_default(pool, Speed),
    }
    { schema, keys, trigger_keys, defaults, takes_shape: takes_shape[i], }
  })
  let bus = @read.bus_reader()
  let cursor = @read.control_cursor(bus)
  let pool_profiles = ReadOnlyArray::from_array(
    [
      for i, pool in pools => {
        @session.pool_profile(
          keys=layouts[i].keys,
          max_voices=pool.max_voices(),
          has_body=pool.has_body(),
        )
      }
    ],
  )
  let session = @session.create(clock, frames, pool_profiles)
  let rows = FixedArray::makei(256, _ => NoteRow(max_slots))
  {
    layouts,
    session,
    bus,
    cursor,
    live_feed: { binding: rows[0].binding, bus, clock, },
    obs_feed: {
      row: rows[0],
      bus,
      clock,
      sample: 0L,
      material: 0.0,
      report: None,
    },
    place_reader: @read.place_reader(cursor),
    rows,
    voices: FixedArray::makei(pools.length(), i => {
      FixedArray::makei(pools[i].max_voices(), _ => NoteRow(max_slots))
    }),
    reservations: FixedArray::makei(pools.length(), i => {
      @read.reservation(pools[i].max_voices())
    }),
    run: @session.run(session),
    stop: @read.OPEN_END,
    catalog: @sound.Catalog::standard(),
    carried: 0,
    observer: None,
  }
}

///|
/// What keeps a score that it plays: the notes that sound and those to start.
fn CompiledPlayback::readers(
  self : CompiledPlayback,
) -> FixedArray[@read.Follower] {
  let readers = self.rows.iter().map(row => row.binding).to_array()
  for pool in self.voices {
    for voice in pool {
      readers.push(voice.binding)
    }
  }
  FixedArray::from_array(readers[:])
}

///|
fn CompiledPlayback::reset(self : CompiledPlayback) -> Unit {
  @session.detach(self.session)
  self.stop = @read.OPEN_END
  self.carried = 0
  for row in self.rows {
    @read.retire(row.binding)
  }
  for pool in self.voices {
    for row in pool {
      @read.retire(row.binding)
      row.gated = false
    }
  }
}

///|
fn CompiledPlayback::install(
  self : CompiledPlayback,
  stop : Int64,
  catalog : @sound.Catalog,
) -> Unit {
  self.stop = stop
  self.catalog = catalog
}

///|
/// Drop any attacks rounded to the first frame of the tail. Sounding
/// rows retain their bindings and their original gate deadlines.
fn CompiledPlayback::finish_score(self : CompiledPlayback) -> Unit {
  @session.detach(self.session)
  for i in 0..<self.carried {
    let row = self.rows[i]
    @read.retire(row.binding)
  }
  self.carried = 0
}

///|
pub impl @cuts.Performance for PatternScheduler with fn finish_score(self) {
  self.compiled.finish_score()
}

///|

///|
priv enum ActivationMode {
  FreshStart
  LiveReplace
}

///|
fn CompiledPlayback::required_block_reads(
  self : CompiledPlayback,
  program : @read.Program,
  mode~ : ActivationMode,
) -> Int64 noraise {
  for i, pool in self.reservations {
    @read.reserve_future(pool, @read.follower_maximum(program, i))
    if mode is LiveReplace {
      for voice in self.voices[i] {
        @read.reserve_follower(pool, voice.binding)
      }
    }
  }
  if mode is LiveReplace {
    for i in 0..<self.carried {
      let row = self.rows[i]
      @read.reserve_follower(self.reservations[row.pool], row.binding)
    }
  }
  let mut sum = @read.onset_work(program).to_int64()
  for pool in self.reservations {
    sum += @read.reserved_work(pool)
  }
  sum
}

///|
/// Count readers by image identity. The accepted score itself belongs to
/// the Player even while Ready or Ended. Query scratch owns no image between blocks.
pub fn reader_count(input : ExecutableScore) -> Int32 {
  let material = input.source
  let c = @session.owner(material).compiled
  let mut count = 0
  for slots in c.voices {
    for row in slots {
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
/// Maximum nesting depth of enclosing `let` definitions recorded per onset.
pub const MAX_BINDING_DEPTH : Int32 = @read.DEPTH_LIMIT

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
  mut part_index : Int32
  mut repetition : Int64
  mut sound : @sound.Sound
  mut pitch : Double
  mut duration_samples : Int64
  mut gain : @control.ControlValue
  mut pan : @control.ControlValue
  mut slice_start : @control.ControlValue
  mut slice_end : @control.ControlValue
  mut slice_rate : @control.ControlValue
  mut count : Int32
  bindings : FixedArray[Int64]
}

///|
fn Onset::Onset() -> Onset {
  let absent = @control.ControlValue::absent()
  {
    epoch: 0L,
    atom: 0L,
    frame: 0L,
    position: 0.0,
    part_index: -1,
    repetition: 0L,
    sound: @sound.default_sound,
    pitch: @double.not_a_number,
    duration_samples: 0L,
    gain: absent,
    pan: absent,
    slice_start: absent,
    slice_end: absent,
    slice_rate: absent,
    count: 0,
    bindings: FixedArray::make(3 * @read.DEPTH_LIMIT, 0L),
  }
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
/// Zero-based index into `ScoreInfo::outline()` for song parts, or `-1` for a
/// standalone pattern.
pub fn Onset::part_index(self : Onset) -> Int32 {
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
pub fn Onset::sound(self : Onset) -> @sound.Sound {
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
  let tap = observer.map(report => (@moondsp.VoiceSlice(self.ctx), report))
  for i, pool in self.mix.pools {
    let voices = self.compiled.voices[i]
    pool.observe_voices(
      tap.map(tap => {
        let (slice, report) = tap
        (
          slice,
          slice => report(self.mix.offset, voices[slice.slot].onset, slice),
        )
      }),
    )
  }
}

///|
priv struct NoteRow {
  onset : Onset
  span : @read.Span
  binding : @read.Follower
  /// Single flat control buffer `[0 ..< 23 + max_P]` indexed by `schema`.
  values : FixedArray[@control.ControlValue]
  /// Cached signal serial per `schema` slot, populated at onset when observing.
  serials : FixedArray[Int64]
  mut schema : @read.ParamSchema
  mut pool : Int32
  /// The place that it plays into, or -1.
  mut place : Int32
  mut handle : @moondsp.VoiceHandle
  mut deadline : Int64
  /// The note does not end before this, as its hold goes on until then.
  mut earliest : Int64
  mut gated : Bool
  mut held : Bool
  mut ratio : Double
  mut observing : Bool
}

///|
fn NoteRow::NoteRow(max_slots : Int32) -> NoteRow {
  {
    onset: Onset(),
    span: @read.span(),
    binding: @read.follower(),
    values: FixedArray::make(max_slots, @control.ControlValue::absent()),
    serials: FixedArray::make(max_slots, 0L),
    schema: @read.empty_param_schema(),
    pool: 0,
    place: -1,
    handle: @moondsp.VoiceHandle::from_parts(slot=0, generation=0),
    deadline: 0L,
    earliest: 0L,
    gated: false,
    held: false,
    ratio: 1.0,
    observing: false,
  }
}

///|
fn control_index(k : @control.Control) -> Int32 {
  k.encode()
}

///|
fn NoteRow::slot_of(self : NoteRow, k : @control.Control) -> Int32 {
  let code = k.encode()
  if code < controls.length() {
    code
  } else {
    @read.schema_slot_of_encoded(self.schema, code)
  }
}

///|
fn NoteRow::value(
  self : NoteRow,
  k : @control.Control,
) -> @control.ControlValue {
  let slot = self.slot_of(k)
  if slot >= 0 {
    self.values[slot]
  } else {
    @control.ControlValue::absent()
  }
}

///|
fn NoteRow::serial_of(self : NoteRow, k : @control.Control) -> Int64 {
  let slot = self.slot_of(k)
  if slot >= 0 {
    self.serials[slot]
  } else {
    0L
  }
}

///|
fn NoteRow::cache_serials(
  self : NoteRow,
  keys : ReadOnlyArray[@control.Control],
) -> Unit {
  let slot_count = @read.schema_slot_count(self.schema)
  for j in 0..<slot_count {
    self.serials[j] = 0L
  }
  for k in keys {
    if @read.follows(self.binding, k) {
      let slot = self.slot_of(k)
      if slot >= 0 {
        self.serials[slot] = @read.signal_serial(self.binding, k)
      }
    }
  }
}

///|
fn NoteRow::follows(self : NoteRow, key : @control.Control) -> Bool {
  @read.follows(self.binding, key)
}

///|
/// Reusable feed for steady-state follow pushes without signal observation.
priv struct LiveFollowFeed {
  mut binding : @read.Follower
  bus : @read.BusReader
  clock : @transport.Clock
}

///|
fn LiveFollowFeed::value(
  self : LiveFollowFeed,
  key : @control.Control,
) -> @control.ControlValue {
  @read.sample_if_followed(self.binding, self.bus, key, self.clock)
}

///|
/// Reusable feed for follow pushes with ADR-0037 signal observation using
/// onset-cached serials (zero per-block route walks).
priv struct ObservingFollowFeed {
  mut row : NoteRow
  bus : @read.BusReader
  clock : @transport.Clock
  mut sample : Int64
  mut material : Double
  mut report : ((Int64, Int64, Int64, Double, Double) -> Unit)?
}

///|
fn ObservingFollowFeed::value(
  self : ObservingFollowFeed,
  key : @control.Control,
) -> @control.ControlValue {
  let value = @read.sample_if_followed(
    self.row.binding,
    self.bus,
    key,
    self.clock,
  )
  if !value.is_absent() && self.report is Some(report) {
    let serial = self.row.serial_of(key)
    if serial > 0L {
      report(
        self.sample,
        self.row.onset.epoch,
        serial,
        self.material,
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
    self.compiled.obs_feed.report = None
    for slots in self.compiled.voices {
      for row in slots {
        row.observing = false
      }
    }
  }
}
