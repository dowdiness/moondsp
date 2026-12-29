///|
/// A sample number of a `SampleStore`: a whole number from 0 to
/// 2,147,483,647. A store with fewer entries has no waveform for it.
#valtype
struct SampleNumber {
  entry : Int32
}

///|
pub fn SampleNumber::SampleNumber(
  number : Double,
) -> SampleNumber raise DspValueError {
  guard SampleNumber::is_valid(number) else {
    raise InvalidSampleNumber(number)
  }
  { entry: number.to_int(), }
}

///|
/// `SampleNumber(number)` for `number` known to be accepted, without
/// raising; aborts otherwise.
pub fn SampleNumber::assume_valid(number : Double) -> SampleNumber {
  guard SampleNumber::is_valid(number) else { abort("not a sample number") }
  { entry: number.to_int(), }
}

///|
/// Whether `SampleNumber(number)` accepts `number`.
pub fn SampleNumber::is_valid(number : Double) -> Bool {
  number >= 0.0 && number <= 2147483647.0 && number == number.floor()
}

///|
/// Where a slice of a waveform starts or ends, as a fraction of it: from 0
/// to 1.
#valtype
struct SliceFraction {
  fraction : Double
}

///|
pub fn SliceFraction::SliceFraction(
  fraction : Double,
) -> SliceFraction raise DspValueError {
  guard SliceFraction::is_valid(fraction) else {
    raise InvalidSliceFraction(fraction)
  }
  { fraction, }
}

///|
/// `SliceFraction(fraction)` for `fraction` known to be accepted, without
/// raising; aborts otherwise.
pub fn SliceFraction::assume_valid(fraction : Double) -> SliceFraction {
  guard SliceFraction::is_valid(fraction) else { abort("not a slice fraction") }
  { fraction, }
}

///|
/// Whether `SliceFraction(fraction)` accepts `fraction`.
pub fn SliceFraction::is_valid(fraction : Double) -> Bool {
  fraction >= 0.0 && fraction <= 1.0
}

///|
/// Playback lifecycle of a `SamplePlayer`, kept distinct from a store slot's
/// publication state (`SlotKind`). Fieldless so state transitions allocate
/// nothing on the audio thread.
priv enum PlaybackPhase {
  /// No waveform selected yet (initial or after `reset`).
  Idle
  /// Reading `block_id` at `block_generation`.
  Playing
  /// Finished playback (or triggered on an empty/reserved slot); retains
  /// `layout` without pinning any block.
  Finished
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
struct SamplePlayer {
  store : SampleStore
  mut phase : PlaybackPhase
  mut block_id : BlockId
  mut block_generation : Int32
  mut layout : PcmLayout
  mut number : Int32
  /// The `begin` and `end` fractions the slice was computed from.
  mut begin : Double
  mut end : Double
  /// The slice that plays: waveform samples `first` to `last`, inclusive.
  /// Empty when `last < first`.
  mut first : Int32
  mut last : Int32
  mut position : Double
  cache : PlaybackRate
}

///|
priv struct PlaybackRate {
  mut pitch : Double
  mut speed : Double
  mut loop_samples : Double
  mut rate : Double
}

///|
pub fn SamplePlayer::SamplePlayer(store : SampleStore) -> SamplePlayer {
  {
    store,
    phase: Idle,
    block_id: BlockId(0),
    block_generation: 0,
    layout: Mono,
    number: 0,
    begin: 0.0,
    end: 1.0,
    first: 0,
    last: -1,
    position: 0.0,
    cache: { pitch: 0.0, speed: 0.0, loop_samples: 0.0, rate: 0.0, },
  }
}

///|
/// Forget the waveform and the read position.
pub fn SamplePlayer::reset(self : SamplePlayer) -> Unit {
  self.phase = Idle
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
  self.phase = source.phase
  self.block_id = source.block_id
  self.block_generation = source.block_generation
  self.layout = source.layout
  self.number = source.number
  self.begin = source.begin
  self.end = source.end
  self.first = source.first
  self.last = source.last
  self.position = source.position
  self.cache.pitch = source.cache.pitch
  self.cache.speed = source.cache.speed
  self.cache.loop_samples = source.cache.loop_samples
  self.cache.rate = source.cache.rate
}

///|
/// Mark the waveform this player holds in a scan of its store
/// (`SampleStore::scan`). Checks the block generation before marking so a
/// stale handle from an earlier incomplete scan never pins a newer tenant.
pub fn SamplePlayer::mark_samples(self : SamplePlayer) -> Unit {
  if self.phase is Playing {
    let block = self.store.blocks[self.block_id.0]
    if block.generation == self.block_generation {
      block.marked = true
    } else {
      self.phase = Finished
    }
  }
}

///|
/// The waveform sample nearest `fraction`, from 0 to 1, of `length` samples.
fn slice_bound(fraction : Double, length : Int32) -> Int32 {
  (fraction * length.to_double()).round().to_int()
}

///|
fn clear_stereo(
  left : AudioBuffer,
  right : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  for j in from..<until {
    left.set(j, 0)
    right.set(j, 0)
  }
}

///|
fn compute_playback_rate(
  block : SampleBlock,
  pitch : Double,
  speed : Double,
  loop_samples : Double,
) -> Double {
  let loop_scale = if loop_samples > 0.0 && is_finite(loop_samples) {
    block.frames.0.to_double() / loop_samples
  } else {
    1.0
  }
  loop_scale * @math.pow(2.0, (pitch - block.root.midi) / 12.0) * speed
}

///|
/// Resolved signed sample-playback rate (waveform frames per output frame)
/// for a committed recording at `id` in `store`, matching `SamplePlayer::fill`:
/// combines `loop_samples` tempo fitting, root-pitch transposition, and
/// signed `speed`. Returns `NaN` when `id` has no committed recording
/// (allocates nothing on the audio thread).
pub fn SamplePlayer::playback_rate(
  store : SampleStore,
  id~ : Int32,
  midi_pitch~ : Double,
  speed~ : Double,
  loop_samples~ : Double = 0.0,
) -> Double {
  guard store.has(id~) else { return 0.0 / 0.0 }
  let block = store.blocks[store.slot_block[id].0]
  compute_playback_rate(block, midi_pitch, speed, loop_samples)
}

///|
fn PlaybackRate::resolve(
  self : PlaybackRate,
  block : SampleBlock,
  changed : Bool,
  pitch : Double,
  speed : Double,
  loop_samples : Double,
) -> Double {
  if changed ||
    pitch != self.pitch ||
    speed != self.speed ||
    loop_samples != self.loop_samples {
    self.rate = compute_playback_rate(block, pitch, speed, loop_samples)
    self.pitch = pitch
    self.speed = speed
    self.loop_samples = loop_samples
  }
  self.rate
}

///|
fn interpolate_sample(
  memory : FixedArray[Float],
  index : Int32,
  stride : Int32,
  fraction : Double,
) -> Float {
  let current = memory[index]
  if fraction == 0.0 {
    current
  } else {
    // A fractional position at most `last` lies before the slice's last
    // sample, which lies in the waveform.
    let next = memory[index + stride].to_double()
    let start = current.to_double()
    Float::from_double(start + (next - start) * fraction)
  }
}

///|
/// Write both sides of `[start, end_frame)` and return the recording layout.
/// Mono feeds both sides. The layout survives silence after the final frame.
/// When `pitch_mod` is provided, each frame's playback step is multiplied by
/// `pitch_mod[i]`.
pub fn SamplePlayer::fill(
  self : SamplePlayer,
  output : StereoBuffer,
  start~ : Int32 = 0,
  end_frame~ : Int32 = output.length(),
  number~ : SampleNumber,
  pitch~ : Double,
  speed~ : Double,
  begin~ : SliceFraction = { fraction: 0.0, },
  end~ : SliceFraction = { fraction: 1.0, },
  loop_samples~ : Double = 0.0,
  pitch_mod? : AudioBuffer,
) -> PcmLayout {
  guard start >= 0 && start <= end_frame && end_frame <= output.length() else {
    abort("invalid sample output range")
  }
  if pitch_mod is Some(ratio) {
    guard end_frame <= ratio.length() else {
      abort("invalid sample ratio buffer length")
    }
  }
  let changed = self.phase is Idle || self.number != number.entry
  if changed && start < end_frame {
    self.number = number.entry
    if self.store.has(id=self.number) {
      let id = self.store.slot_block[self.number]
      let block = self.store.blocks[id.0]
      self.phase = Playing
      self.block_id = id
      self.block_generation = block.generation
      self.layout = block.layout
    } else {
      self.phase = Finished
      self.layout = Mono
    }
  }
  let left = output.left
  let right = output.right
  let block = match self.phase {
    Idle => return Mono
    Finished => {
      clear_stereo(left, right, start, end_frame)
      return self.layout
    }
    Playing => {
      let candidate = self.store.blocks[self.block_id.0]
      if candidate.generation != self.block_generation {
        // Stale handle from an incomplete scan: fail safe to silence rather
        // than reading another recording's PCM.
        self.phase = Finished
        clear_stereo(left, right, start, end_frame)
        return self.layout
      }
      candidate
    }
  }
  if start == end_frame {
    return block.layout
  }
  if changed || begin.fraction != self.begin || end.fraction != self.end {
    self.begin = begin.fraction
    self.end = end.fraction
    self.first = slice_bound(self.begin, block.frames.0)
    self.last = slice_bound(self.end, block.frames.0) - 1
  }
  if changed {
    self.position = if speed < 0.0 {
      self.last.to_double()
    } else {
      self.first.to_double()
    }
  }
  let rate = self.cache.resolve(block, changed, pitch, speed, loop_samples)
  let written = match pitch_mod {
    None => self.render(block, output, start, end_frame, rate)
    Some(ratio) =>
      self.render_modulated(block, output, ratio, start, end_frame, rate)
  }
  // A slice can widen next block, but no slice can extend past the recording.
  if written < end_frame ||
    self.position < 0 ||
    self.position > (block.frames.0 - 1).to_double() {
    self.phase = Finished
    clear_stereo(left, right, written, end_frame)
  }
  block.layout
}

///|
/// Return the first unwritten frame. Both channels advance together.
fn SamplePlayer::render(
  self : SamplePlayer,
  block : SampleBlock,
  output : StereoBuffer,
  start : Int32,
  end_frame : Int32,
  rate : Double,
) -> Int32 {
  guard is_finite(rate) else { return start }
  let memory = self.store.memory
  let stride = block.layout.width()
  let left = output.left
  let right = output.right
  let mut i = start
  while i < end_frame {
    let position = self.position
    guard position >= self.first.to_double() &&
      position <= self.last.to_double() else {
      break
    }
    let whole = position.to_int()
    let fraction = position - whole.to_double()
    let index = block.start + whole * stride
    let l = interpolate_sample(memory, index, stride, fraction)
    let r = if block.layout is Stereo {
      interpolate_sample(memory, index + 1, stride, fraction)
    } else {
      l
    }
    left.set(i, l)
    right.set(i, r)
    self.position = position + rate
    i += 1
  }
  i
}

///|
/// Per-sample pitch-ratio modulated playback loop.
fn SamplePlayer::render_modulated(
  self : SamplePlayer,
  block : SampleBlock,
  output : StereoBuffer,
  ratio : AudioBuffer,
  start : Int32,
  end_frame : Int32,
  rate : Double,
) -> Int32 {
  guard is_finite(rate) else { return start }
  let memory = self.store.memory
  let stride = block.layout.width()
  let left = output.left
  let right = output.right
  let mut i = start
  while i < end_frame {
    let m = ratio.get(i).to_double()
    guard is_finite(m) else { break }
    let position = self.position
    guard position >= self.first.to_double() &&
      position <= self.last.to_double() else {
      break
    }
    let whole = position.to_int()
    let fraction = position - whole.to_double()
    let index = block.start + whole * stride
    let l = interpolate_sample(memory, index, stride, fraction)
    let r = if block.layout is Stereo {
      interpolate_sample(memory, index + 1, stride, fraction)
    } else {
      l
    }
    left.set(i, l)
    right.set(i, r)
    self.position = position + rate * m
    i += 1
  }
  i
}
