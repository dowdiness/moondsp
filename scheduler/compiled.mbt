///|
let controls : FixedArray[@control.Control] = @control.Control::all()

///|
let drums : Array[@sound.Drum] = @sound.Drum::all()

///|
let instruments : Array[@sound.Instrument] = @sound.Instrument::all()

///|
let default_instrument : Int32 = instruments
  .search(@sound.Instrument::default())
  .unwrap()

///|
priv struct CompiledPlayback {
  keys : FixedArray[FixedArray[@control.Control]]
  session : @session.Session
  bus : @read.BusReader
  rows : FixedArray[NoteRow]
  voices : FixedArray[FixedArray[NoteRow]]
  reservations : FixedArray[@read.Reservation]
  run : @read.Performance
  mut end : @time.Rational?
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
      for k in controls if k.follows() && pools[i].control(k) is Some(_) => k
    ]
    FixedArray::from_array(selected[:])
  })
  let bus = @read.bus_reader()
  let session = @session.create(clock, frames, keys)
  {
    keys,
    session,
    bus,
    rows: FixedArray::makei(256, _ => NoteRow(clock, bus)),
    voices: FixedArray::makei(pools.length(), i => {
      FixedArray::makei(pools[i].max_voices(), _ => NoteRow(clock, bus))
    }),
    reservations: FixedArray::makei(pools.length(), i => {
      @read.reservation(pools[i].max_voices())
    }),
    run: @session.run(session),
    end: None,
    stop: -1L,
    catalog: @sound.Catalog::empty(),
    carried: 0,
    observer: None,
  }
}

///|
fn CompiledPlayback::reset(self : CompiledPlayback) -> Unit {
  @session.detach(self.session)
  self.end = None
  self.stop = -1L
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
fn CompiledPlayback::start(
  self : CompiledPlayback,
  candidate : @session.BoundScore[PatternScheduler],
) -> Unit {
  let m = candidate
  @session.restart(candidate)
  self.end = @session.ending(m)
  self.catalog = @session.catalog(m)
}

///|
fn CompiledPlayback::replace(
  self : CompiledPlayback,
  change : @read.ScoreMatch,
  candidate : @session.BoundScore[PatternScheduler],
) -> Bool {
  guard @session.replace(candidate, change) else { return false }
  let next = candidate
  self.end = @session.ending(next)
  self.catalog = @session.catalog(next)
  true
}

///|
fn CompiledPlayback::reserved(
  self : CompiledPlayback,
  program : @read.Program,
  continuing : Bool,
) -> Int64 {
  for i, pool in self.reservations {
    @read.reserve_future(pool, @read.follower_maximum(program, i))
    if continuing {
      for voice in self.voices[i] {
        @read.reserve_follower(pool, voice.binding)
      }
    }
  }
  if continuing {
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
pub fn reader_count(input : @port.Candidate[PatternScheduler]) -> Int32 {
  let material = input.0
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
/// A borrowed observation. Only scalar identities are copied from the query.
pub struct Onset {
  priv mut epoch : Int64
  priv mut atom : Int64
  priv mut frame : Int64
  priv mut position : Double
  priv mut drum : @sound.Drum
  priv mut instrument : @sound.Instrument
  priv mut sample : @sound.Sample?
  priv mut pitch : Double
  priv mut count : Int32
  priv bindings : FixedArray[Int64]
}

///|
fn Onset::Onset() -> Onset {
  {
    epoch: 0L,
    atom: 0L,
    frame: 0L,
    position: 0.0,
    drum: Bd,
    instrument: instruments[default_instrument],
    sample: None,
    pitch: @double.not_a_number,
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
pub fn Onset::pitch(self : Onset) -> Double {
  self.pitch
}

///|
pub fn Onset::sound(self : Onset) -> @sound.Sound {
  if self.pitch.is_nan() {
    Hit(self.drum)
  } else if self.sample is Some(s) {
    Play(s, pitch=self.pitch)
  } else {
    Note(self.instrument, pitch=self.pitch)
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
  guard observer is Some(report) else {
    self.observe_onsets(None)
    return
  }
  let row = Onset()
  let scratch = Array::make(row.bindings.length(), 0.0)
  self.observe_onsets(
    Some((sample, event) => {
      let origin = event.origin()
      row.epoch = origin.atom().epoch().serial()
      row.atom = origin.atom().serial()
      row.frame = match event.source_frame() {
        Some(frame) => frame.serial()
        None => 0L
      }
      row.position = event.source_start()
      row.sample = None
      match event.event().value.sound {
        Hit(d) => {
          row.drum = d
          row.pitch = @double.not_a_number
        }
        Note(v, pitch~) => {
          row.instrument = v
          row.pitch = pitch
        }
        Play(s, pitch~) => {
          row.sample = Some(s)
          row.pitch = pitch
        }
      }
      row.count = origin.write_binding_serials(scratch, 0, @read.DEPTH_LIMIT)
      for i in 0..<(3 * row.count) {
        row.bindings[i] = scratch[i].to_int64()
      }
      report(sample, row)
    }),
  )
}

///|
priv struct NoteRow {
  onset : Onset
  span : @read.Span
  binding : @read.Follower
  source : @moondsp.FollowSource[@control.Control]
  values : FixedArray[@control.ControlValue]
  signals : FixedArray[@identity.SourceAtomId?]
  mut pool : Int32
  mut handle : @moondsp.VoiceHandle
  mut deadline : Int64
  mut gated : Bool
  mut held : Bool
  mut ratio : Double
  mut observing : Bool
}

///|
fn NoteRow::NoteRow(clock : @transport.Clock, bus : @read.BusReader) -> NoteRow {
  let binding = @read.follower()
  {
    onset: Onset(),
    span: @read.span(),
    binding,
    source: @moondsp.FollowSource::bind(binding, tracks=@read.follows, sample=(
      f,
      k,
    ) => @read.sample(f, bus, k, clock)),
    values: FixedArray::make(controls.length(), @control.ControlValue::absent()),
    signals: FixedArray::make(controls.length(), None),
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
  for i, key in controls {
    if k == key {
      return i
    }
  }
  abort("unknown control")
}

///|
fn NoteRow::value(
  self : NoteRow,
  k : @control.Control,
) -> @control.ControlValue {
  self.values[control_index(k)]
}

///|
fn NoteRow::source(self : NoteRow) -> @moondsp.FollowSource[@control.Control] {
  self.source
}
