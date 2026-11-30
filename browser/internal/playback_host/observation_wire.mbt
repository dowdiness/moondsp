// The AudioWorklet reads observations as flat rows of doubles
// (`web/playback-observations.js`). The player reports each observation to
// the recorders here, which encode it into preallocated rows at once: the
// newest rows are kept, and an observation overwritten, or whose ids or
// sample a JavaScript number cannot hold exactly, counts as dropped.

///|
const WIRE_CAPACITY : Int32 = 256

///|
/// `[sample, epoch, atom serial, frame serial, local start, pitch, binding
/// count, then reference/binding/definition serial triples]`.
const ONSET_ROW_WIDTH : Int32 = 103

///|
const ONSET_MAX_BINDINGS : Int32 = 32

///|
/// `[sample, source epoch, source serial, material time in cycles, value]`.
const SIGNAL_ROW_WIDTH : Int32 = 5

///|
/// A ring of encoded rows of one kind, oldest first from `head`.
priv struct WireRows {
  rows : Array[Double]
  width : Int32
  mut head : Int32
  mut count : Int32
  mut dropped : Int32
}

///|
let onset_wire : WireRows = {
  rows: Array::make(WIRE_CAPACITY * ONSET_ROW_WIDTH, 0.0),
  width: ONSET_ROW_WIDTH,
  head: 0,
  count: 0,
  dropped: 0,
}

///|
let signal_wire : WireRows = {
  rows: Array::make(WIRE_CAPACITY * SIGNAL_ROW_WIDTH, 0.0),
  width: SIGNAL_ROW_WIDTH,
  head: 0,
  count: 0,
  dropped: 0,
}

///|
fn WireRows::reset(self : WireRows) -> Unit {
  self.head = 0
  self.count = 0
  self.dropped = 0
}

///|
/// Where the next row goes: past the newest, or over the oldest when full.
fn WireRows::next_base(self : WireRows) -> Int32 {
  (self.head + self.count) % WIRE_CAPACITY * self.width
}

///|
/// Keep the row just written at `next_base`.
fn WireRows::commit(self : WireRows) -> Unit {
  if self.count == WIRE_CAPACITY {
    self.head = (self.head + 1) % WIRE_CAPACITY
    self.dropped += 1
  } else {
    self.count += 1
  }
}

///|
/// Whether row `index` is kept. A plain `Bool`: an `Option` of an index would
/// box on wasm-gc, and fields are read on the audio thread.
fn WireRows::kept(self : WireRows, index : Int32) -> Bool {
  index >= 0 && index < self.count
}

///|
/// Where kept row `index` starts.
fn WireRows::base(self : WireRows, index : Int32) -> Int32 {
  (self.head + index) % WIRE_CAPACITY * self.width
}

///|
fn is_wire_safe(value : Int64) -> Bool {
  value >= 0L && value <= 9007199254740991L
}

///|
/// Encode the onset of `source` at `sample`. A missing frame is serial 0
/// with start -1, and a drum hit has no pitch, which is NaN.
fn record_onset(
  sample : Int64,
  source : @pattern.EventWithOrigin[@score.ScoreEvent],
) -> Unit {
  let origin = source.origin()
  let epoch = origin.atom().epoch()
  let frame_fits = match source.source_frame() {
    Some(frame) => frame.epoch() == epoch && is_wire_safe(frame.serial())
    None => true
  }
  let rows = onset_wire.rows
  let base = onset_wire.next_base()
  guard is_wire_safe(sample) &&
    is_wire_safe(epoch.serial()) &&
    is_wire_safe(origin.atom().serial()) &&
    frame_fits else {
    onset_wire.dropped += 1
    return
  }
  let bindings = origin.write_binding_serials(
    rows,
    base + 7,
    ONSET_MAX_BINDINGS,
  )
  guard bindings >= 0 else {
    onset_wire.dropped += 1
    return
  }
  rows[base] = sample.to_double()
  rows[base + 1] = epoch.serial().to_double()
  rows[base + 2] = origin.atom().serial().to_double()
  match source.source_frame() {
    Some(frame) => {
      rows[base + 3] = frame.serial().to_double()
      rows[base + 4] = source.source_start()
    }
    None => {
      rows[base + 3] = 0.0
      rows[base + 4] = -1.0
    }
  }
  rows[base + 5] = match source.event().value.sound {
    Note(_, pitch~) | Play(_, pitch~) => pitch
    Hit(_) => @double.not_a_number
  }
  rows[base + 6] = bindings.to_double()
  onset_wire.commit()
}

///|
/// Field `field` of kept onset row `index`; 0 outside the row.
fn onset_field(index : Int32, field : Int32) -> Double {
  guard onset_wire.kept(index) && field >= 0 && field < ONSET_ROW_WIDTH else {
    return 0.0
  }
  let base = onset_wire.base(index)
  guard field < 7 || field < 7 + onset_wire.rows[base + 6].to_int() * 3 else {
    return 0.0
  }
  onset_wire.rows[base + field]
}

///|
/// Encode what a voice read from `signal` at the block starting at `sample`.
/// Voices that read one signal at one material time in a block give one row:
/// chord tones that follow a signal read the same value.
fn record_signal(
  sample : Int64,
  signal : @identity.SourceAtomId,
  material : Double,
  value : Double,
) -> Unit {
  let epoch = signal.epoch().serial().to_double()
  let serial = signal.serial().to_double()
  guard is_wire_safe(sample) &&
    is_wire_safe(signal.epoch().serial()) &&
    is_wire_safe(signal.serial()) else {
    signal_wire.dropped += 1
    return
  }
  // This block's rows are the newest ones.
  let mut index = signal_wire.count - 1
  while signal_wire.kept(index) &&
        signal_wire.rows[signal_wire.base(index)] == sample.to_double() {
    let base = signal_wire.base(index)
    if signal_wire.rows[base + 1] == epoch &&
      signal_wire.rows[base + 2] == serial &&
      signal_wire.rows[base + 3] == material {
      return
    }
    index -= 1
  }
  let base = signal_wire.next_base()
  signal_wire.rows[base] = sample.to_double()
  signal_wire.rows[base + 1] = epoch
  signal_wire.rows[base + 2] = serial
  signal_wire.rows[base + 3] = material
  signal_wire.rows[base + 4] = value
  signal_wire.commit()
}

///|
/// Field `field` of kept signal row `index`; 0 outside the row.
fn signal_field(index : Int32, field : Int32) -> Double {
  guard signal_wire.kept(index) && field >= 0 && field < SIGNAL_ROW_WIDTH else {
    return 0.0
  }
  signal_wire.rows[signal_wire.base(index) + field]
}
