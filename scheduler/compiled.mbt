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
/// Cap on direct-indexed local parameter slots (`0 ..< 1024`, covering up to
/// 512 onset + 512 follow parameters per instrument without allocating a huge
/// table for sparse high IDs up to `MAX_PARAM_INDICES`).
const DIRECT_PARAM_SLOT_CAP : Int32 = 1024

///|
/// Build a bounded direct-indexed table mapping `Control::encoded_local_slot()`
/// (`0 ..< DIRECT_PARAM_SLOT_CAP`) to a pool's `param_values` index (or `-1`).
fn build_param_slots(
  params : FixedArray[@control.Control],
) -> FixedArray[Int32] {
  let mut max_slot = -1
  for p in params {
    let slot = @control.Control::encoded_local_slot(p.encode())
    if slot >= 0 && slot < DIRECT_PARAM_SLOT_CAP && slot > max_slot {
      max_slot = slot
    }
  }
  if max_slot < 0 {
    return FixedArray::make(0, -1)
  }
  let table = FixedArray::make(max_slot + 1, -1)
  for i, p in params {
    let slot = @control.Control::encoded_local_slot(p.encode())
    if slot >= 0 && slot < DIRECT_PARAM_SLOT_CAP {
      table[slot] = i
    }
  }
  table
}

///|
/// Resolve an encoded instrument parameter key to its `param_values` index in
/// O(1) for dense slots `< DIRECT_PARAM_SLOT_CAP`, falling back to scanning
/// `params` only for sparse IDs above the direct-table cap.
fn lookup_param_slot(
  slots : FixedArray[Int32],
  params : FixedArray[@control.Control],
  code : Int32,
) -> Int32 {
  let local_slot = @control.Control::encoded_local_slot(code)
  if local_slot < 0 {
    return -1
  }
  if local_slot < slots.length() {
    return slots[local_slot]
  }
  if local_slot < DIRECT_PARAM_SLOT_CAP {
    return -1
  }
  for i, p in params {
    if p.encode() == code {
      return i
    }
  }
  -1
}

///|
priv struct CompiledPlayback {
  keys : FixedArray[ReadOnlyArray[@control.Control]]
  /// `keys` without `Duck`, for the notes that turn the others down.
  trigger_keys : FixedArray[ReadOnlyArray[@control.Control]]
  pool_params : FixedArray[FixedArray[@control.Control]]
  pool_param_slots : FixedArray[FixedArray[Int32]]
  pool_defaults : FixedArray[PoolDefaults]
  session : @session.Session
  bus : @read.BusReader
  cursor : @read.ControlCursor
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
  clock : @transport.Clock,
  frames : @transport.BlockFrames,
) -> CompiledPlayback {
  let keys = FixedArray::makei(pools.length(), i => {
    let selected = [
      for k in pools[i].bound_keys() if k.follows() &&
      pools[i].control(k) is Some(_) => k
    ]
    ReadOnlyArray::from_array(selected)
  })
  let trigger_keys = keys.map(keys => {
    let others = [ for k in keys if !(k is Duck) => k ]
    ReadOnlyArray::from_array(others)
  })
  let mut max_params = 0
  let pool_params = FixedArray::makei(pools.length(), i => {
    let params : Array[@control.Control] = []
    for k in pools[i].bound_keys() {
      if k.is_instrument_param() && !params.contains(k) {
        params.push(k)
      }
    }
    for k in pools[i].body_keys() {
      if k.is_instrument_param() && !params.contains(k) {
        params.push(k)
      }
    }
    if params.length() > max_params {
      max_params = params.length()
    }
    FixedArray::from_array(params[:])
  })
  let pool_param_slots = FixedArray::makei(pools.length(), i => {
    build_param_slots(pool_params[i])
  })
  let bus = @read.bus_reader()
  let cursor = @read.control_cursor(bus)
  let pool_profiles = ReadOnlyArray::from_array(
    [
      for i, pool in pools => {
        @session.pool_profile(
          keys=ReadOnlyArray::from_array(keys[i][:]),
          max_voices=pool.max_voices(),
        )
      }
    ],
  )
  let pool_defaults = FixedArray::makei(pools.length(), i => {
    let pool = pools[i]
    {
      gain: pool_default(pool, Gain),
      pan: pool_default(pool, Pan),
      begin: pool_default(pool, Begin),
      end: pool_default(pool, End),
      speed: pool_default(pool, Speed),
    }
  })
  let session = @session.create(clock, frames, pool_profiles)
  {
    keys,
    trigger_keys,
    session,
    pool_params,
    pool_param_slots,
    pool_defaults,
    bus,
    cursor,
    rows: FixedArray::makei(256, _ => NoteRow(clock, bus, max_params)),
    voices: FixedArray::makei(pools.length(), i => {
      FixedArray::makei(pools[i].max_voices(), _ => {
        NoteRow(clock, bus, max_params)
      })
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
pub struct Onset {
  priv mut epoch : Int64
  priv mut atom : Int64
  priv mut frame : Int64
  priv mut position : Double
  priv mut part_index : Int32
  priv mut repetition : Int64
  priv mut sound : @sound.Sound
  priv mut pitch : Double
  priv mut duration_samples : Int64
  priv mut gain : @control.ControlValue
  priv mut pan : @control.ControlValue
  priv mut slice_start : @control.ControlValue
  priv mut slice_end : @control.ControlValue
  priv mut slice_rate : @control.ControlValue
  priv mut count : Int32
  priv bindings : FixedArray[Int64]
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
  source : @moondsp.FollowSource[@control.Control]
  values : FixedArray[@control.ControlValue]
  signals : FixedArray[@identity.SourceAtomId?]
  param_keys : FixedArray[@control.Control]
  param_values : FixedArray[@control.ControlValue]
  param_signals : FixedArray[@identity.SourceAtomId?]
  mut param_count : Int32
  mut pool : Int32
  mut handle : @moondsp.VoiceHandle
  mut deadline : Int64
  mut gated : Bool
  mut held : Bool
  mut ratio : Double
  mut observing : Bool
}

///|
fn NoteRow::NoteRow(
  clock : @transport.Clock,
  bus : @read.BusReader,
  max_params : Int32,
) -> NoteRow {
  let binding = @read.follower()
  {
    onset: Onset(),
    span: @read.span(),
    binding,
    source: @moondsp.FollowSource::bind(binding, tracks=@read.follows, sample=(
      f,
      k,
    ) => {
      // The arena can take the score back while the note still sounds.
      if @read.follows(f, k) {
        @read.sample(f, bus, k, clock)
      } else {
        @control.ControlValue::absent()
      }
    }),
    values: FixedArray::make(controls.length(), @control.ControlValue::absent()),
    signals: FixedArray::make(controls.length(), None),
    param_keys: FixedArray::make(
      max_params,
      @control.Control::OnsetParam(0, instrument=0),
    ),
    param_values: FixedArray::make(max_params, @control.ControlValue::absent()),
    param_signals: FixedArray::make(max_params, None),
    param_count: 0,
    pool: 0,
    handle: @moondsp.VoiceHandle::from_parts(slot=0, generation=0),
    deadline: 0L,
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
fn NoteRow::param_slot(self : NoteRow, k : @control.Control) -> Int32 {
  for i in 0..<self.param_count {
    if self.param_keys[i] == k {
      return i
    }
  }
  -1
}

///|
fn NoteRow::value(
  self : NoteRow,
  k : @control.Control,
) -> @control.ControlValue {
  if k.is_instrument_param() {
    let slot = self.param_slot(k)
    if slot >= 0 {
      self.param_values[slot]
    } else {
      @control.ControlValue::absent()
    }
  } else {
    self.values[control_index(k)]
  }
}

///|
fn NoteRow::signal_atom(
  self : NoteRow,
  k : @control.Control,
) -> @identity.SourceAtomId? {
  if k.is_instrument_param() {
    let slot = self.param_slot(k)
    if slot >= 0 {
      self.param_signals[slot]
    } else {
      None
    }
  } else {
    self.signals[control_index(k)]
  }
}

///|
fn NoteRow::set_signal_atom(
  self : NoteRow,
  k : @control.Control,
  atom : @identity.SourceAtomId?,
) -> Unit {
  if k.is_instrument_param() {
    let slot = self.param_slot(k)
    if slot >= 0 {
      self.param_signals[slot] = atom
    }
  } else {
    self.signals[control_index(k)] = atom
  }
}

///|
fn NoteRow::source(self : NoteRow) -> @moondsp.FollowSource[@control.Control] {
  self.source
}

///|
/// The realtime path observes already compiled bindings.
pub fn PatternScheduler::observe_signals(
  self : PatternScheduler,
  observer : ((Int64, @identity.SourceAtomId, Double, Double) -> Unit)?,
) -> Unit {
  self.signal_observer = observer
  if observer is None {
    for slots in self.compiled.voices {
      for row in slots {
        row.observing = false
      }
    }
  }
}
