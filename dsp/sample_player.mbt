///|
/// A sample number of a `SampleStore`: a whole number from 0 to
/// 2,147,483,647. A store with fewer entries has no waveform for it.
#valtype
pub struct SampleNumber {
  priv entry : Int32
}

///|
pub fn SampleNumber::SampleNumber(
  number : Double,
) -> SampleNumber raise DspValueError {
  guard is_sample_number(number) else { raise InvalidSampleNumber(number) }
  { entry: number.to_int(), }
}

///|
/// `SampleNumber(number)` for `number` known to be accepted, without
/// raising; aborts otherwise.
pub fn SampleNumber::from_valid(number : Double) -> SampleNumber {
  guard is_sample_number(number) else { abort("not a sample number") }
  { entry: number.to_int(), }
}

///|
/// Whether `SampleNumber(number)` accepts `number`.
pub fn is_sample_number(number : Double) -> Bool {
  number >= 0.0 && number <= 2147483647.0 && number == number.floor()
}

///|
/// Where a slice of a waveform starts or ends, as a fraction of it: from 0
/// to 1.
#valtype
pub struct SliceFraction {
  priv fraction : Double
}

///|
pub fn SliceFraction::SliceFraction(
  fraction : Double,
) -> SliceFraction raise DspValueError {
  guard is_slice_fraction(fraction) else {
    raise InvalidSliceFraction(fraction)
  }
  { fraction, }
}

///|
/// `SliceFraction(fraction)` for `fraction` known to be accepted, without
/// raising; aborts otherwise.
pub fn SliceFraction::from_valid(fraction : Double) -> SliceFraction {
  guard is_slice_fraction(fraction) else { abort("not a slice fraction") }
  { fraction, }
}

///|
/// Whether `SliceFraction(fraction)` accepts `fraction`.
pub fn is_slice_fraction(fraction : Double) -> Bool {
  fraction >= 0.0 && fraction <= 1.0
}

///|
/// Plays one waveform of a `SampleStore` (ADR-0026).
///
/// The player takes its waveform from the store the first time it renders
/// after a reset, or when its sample number changes, and keeps it: a waveform
/// the store replaces later plays to its end. Its state is that waveform and
/// a read position, and `reset` clears both. The slice follows `begin` and
/// `end` as they arrive; a voice keeps them fixed from its onset because
/// those controls do not follow (`Control::follows`).
///
/// Playback ends when the read position leaves the slice, or when the pitch
/// and speed give a rate that is not finite: the player lets go
/// of its waveform and stays silent until it takes one again. Until then,
/// `mark_samples` marks its waveform in a store scan, so the store keeps a
/// replaced waveform's memory while the player reads it.
pub struct SamplePlayer {
  priv store : SampleStore
  priv mut bound : Bool
  priv mut number : Int32
  priv mut start : Int32
  /// The store block of its waveform, `None` when it holds no memory.
  priv mut block : Int32?
  /// 0 when it has no waveform.
  priv mut length : Int32
  /// The `begin` and `end` fractions the slice was computed from.
  priv mut begin : Double
  priv mut end : Double
  /// The slice that plays: waveform samples `first` to `last`, inclusive.
  /// Empty when `last < first`.
  priv mut first : Int32
  priv mut last : Int32
  priv mut root : Double
  priv mut position : Double
  /// Whether `rate` was computed from `pitch`, `speed`, `loop_samples` and root.
  priv mut rate_known : Bool
  priv mut pitch : Double
  priv mut speed : Double
  priv mut loop_samples : Double
  /// Waveform samples advanced per output sample.
  priv mut rate : Double
}

///|
pub fn SamplePlayer::SamplePlayer(store : SampleStore) -> SamplePlayer {
  {
    store,
    bound: false,
    number: 0,
    start: 0,
    block: None,
    length: 0,
    begin: 0.0,
    end: 1.0,
    first: 0,
    last: -1,
    root: 0.0,
    position: 0.0,
    rate_known: false,
    pitch: 0.0,
    speed: 0.0,
    loop_samples: 0.0,
    rate: 0.0,
  }
}

///|
/// Forget the waveform and the read position.
pub fn SamplePlayer::reset(self : SamplePlayer) -> Unit {
  self.bound = false
  self.block = None
  self.number = 0
  self.start = 0
  self.length = 0
  self.first = 0
  self.last = -1
  self.root = 0.0
  self.position = 0.0
  self.rate_known = false
  self.loop_samples = 0.0
  self.rate = 0.0
}

///|
/// Copy the waveform and read position from another player of the same
/// store, so a graph that replaces another keeps playing. Both graphs are
/// compiled with the same `DspContext`, so they share its store. Resets
/// this player when the players read different stores so no stale playback
/// state or block pin remains.
pub fn SamplePlayer::copy_state_from(
  self : SamplePlayer,
  source : SamplePlayer,
) -> Unit {
  if !physical_equal(self.store, source.store) {
    self.reset()
    return
  }
  self.bound = source.bound
  self.number = source.number
  self.block = source.block
  self.start = source.start
  self.length = source.length
  self.begin = source.begin
  self.end = source.end
  self.first = source.first
  self.last = source.last
  self.root = source.root
  self.position = source.position
  self.rate_known = source.rate_known
  self.pitch = source.pitch
  self.speed = source.speed
  self.loop_samples = source.loop_samples
  self.rate = source.rate
}

///|
fn SamplePlayer::bind(
  self : SamplePlayer,
  number : Int32,
  speed : Double,
  begin : Double,
  end : Double,
) -> Unit {
  let store = self.store
  self.bound = true
  self.number = number
  if number < store.lengths.length() && store.lengths[number] is Some(length) {
    self.block = store.blocks[number]
    self.start = store.starts[number]
    self.length = length
    self.root = store.roots[number]
  } else {
    self.block = None
    self.start = 0
    self.length = 0
    self.root = 0.0
  }
  self.slice(begin, end)
  self.position = if speed < 0.0 {
    self.last.to_double()
  } else {
    self.first.to_double()
  }

  // The root may differ, so the next tick recomputes the rate.
  self.rate_known = false
}

///|
/// Play waveform samples from `begin × length` up to, not including,
/// `end × length`, each rounded to the nearest sample.
fn SamplePlayer::slice(
  self : SamplePlayer,
  begin : Double,
  end : Double,
) -> Unit {
  self.begin = begin
  self.end = end
  self.first = slice_bound(begin, self.length)
  self.last = slice_bound(end, self.length) - 1
}

///|
/// End playback by letting go of the waveform: once no scan marks it, its
/// memory may hold another one.
fn SamplePlayer::finish(self : SamplePlayer) -> Unit {
  self.block = None
  self.length = 0
  self.first = 0
  self.last = -1
}

///|
/// Mark the waveform this player holds in a scan of its store
/// (`SampleStore::begin_scan`).
pub fn SamplePlayer::mark_samples(self : SamplePlayer) -> Unit {
  if self.block is Some(block) {
    self.store.mark(block)
  }
}

///|
/// The waveform sample nearest `fraction`, from 0 to 1, of `length` samples.
fn slice_bound(fraction : Double, length : Int32) -> Int32 {
  (fraction * length.to_double()).round().to_int()
}

///|
/// The next sample of sample `number` at MIDI pitch `pitch`, times `speed`,
/// read from the read position with linear interpolation. A waveform plays at
/// its recorded rate at its root pitch and speed 1; a negative speed plays
/// backwards. Only the slice from `begin` to `end` plays. Outside the slice,
/// or for a number the store has no waveform for yet (ADR-0026 Decision 5),
/// it is 0, and once the read position leaves the slice, or `pitch` and
/// `speed` give a rate that is not finite, it stays 0.
pub fn SamplePlayer::tick(
  self : SamplePlayer,
  number~ : SampleNumber,
  pitch~ : Double,
  speed~ : Double,
  begin~ : SliceFraction = { fraction: 0.0, },
  end~ : SliceFraction = { fraction: 1.0, },
  loop_samples~ : Double = 0.0,
) -> Float {
  let begin = begin.fraction
  let end = end.fraction
  if !self.bound || self.number != number.entry {
    self.bind(number.entry, speed, begin, end)
  } else if begin != self.begin || end != self.end {
    self.slice(begin, end)
  }
  if !self.rate_known ||
    pitch != self.pitch ||
    speed != self.speed ||
    loop_samples != self.loop_samples {
    self.rate_known = true
    let loop_scale = if loop_samples > 0.0 && is_finite(loop_samples) {
      self.length.to_double() / loop_samples
    } else {
      1.0
    }
    let rate = loop_scale * @math.pow(2.0, (pitch - self.root) / 12.0) * speed
    self.pitch = pitch
    self.speed = speed
    self.loop_samples = loop_samples
    if is_finite(rate) {
      self.rate = rate
    } else {
      self.finish()
    }
  }
  let position = self.position
  guard position >= self.first.to_double() && position <= self.last.to_double() else {
    self.finish()
    return 0.0
  }
  let memory = self.store.memory
  let whole = position.to_int()
  let fraction = position - whole.to_double()
  let current = memory[self.start + whole]
  self.position = position + self.rate
  if fraction == 0.0 {
    current
  } else {
    // A fractional position at most `last` lies before the slice's last
    // sample, which lies in the waveform.
    let next = memory[self.start + whole + 1].to_double()
    let start = current.to_double()
    Float::from_double(start + (next - start) * fraction)
  }
}

///|
/// Fill `output` with the next samples, as `tick` makes them.
pub fn SamplePlayer::process(
  self : SamplePlayer,
  context : DspContext,
  output : AudioBuffer,
  number~ : SampleNumber,
  pitch~ : Double,
  speed~ : Double,
  begin~ : SliceFraction = { fraction: 0.0, },
  end~ : SliceFraction = { fraction: 1.0, },
  loop_samples~ : Double = 0.0,
) -> Unit {
  let sample_count = effective_sample_count(context, output)
  for index in 0..<sample_count {
    output.set(
      index,
      self.tick(number~, pitch~, speed~, begin~, end~, loop_samples~),
    )
  }
  for index in sample_count..<output.length() {
    output.set(index, 0.0)
  }
}
