///|
/// One reader per playback thread. No score, event or voice retains it.
struct BusReader {
  time : Position
  age : Position
  mut speed : Int64
  mut span : Int64
  mut before : Bool
  mut visits : Int32
}

///|
pub fn bus_reader() -> BusReader {
  {
    time: Position(),
    age: Position(),
    speed: 1L,
    span: 1L,
    before: false,
    visits: 0,
  }
}

///|
// Loop: both endpoints are ticks, or one is a whole onset and one a tick.
// Song: the position is already section-local, with zero entry offset.
fn since(age : Position, t : Position, tick : Int64, ticks : Int64) -> Unit {
  age.mixed(t.c, t.num, t.den)
  if tick != 0L {
    subtract(age, tick, ticks)
  }
}

///|
// Do not form the product of the age denominator and the path denominator.
fn BusReader::progress(self : BusReader, n : Int64, d : Int64) -> Double {
  let a = self.age
  let speed = self.speed * n
  let span = self.span * d
  if a.c < 0L || (a.c == 0L && a.num == 0L) {
    return 0.0
  }
  if a.c >= span {
    return 1.0
  }
  let rest = span - a.c * speed
  if rest <= 0L ||
    (rest < speed && compare_slot(a.num, speed, a.den, rest) >= 0) {
    return 1.0
  }
  // The exact comparisons above leave a value strictly inside the ramp.
  // Convert the ratio once, without rounding the elapsed cycles first.
  let grid = a.den.to_double()
  let elapsed = a.c.to_double() * grid + a.num.to_double()
  (elapsed * speed.to_double() / (grid * span.to_double())).min(1.0)
}

///|
fn image_score_i64(w : Image, pos : Int32) -> Int64 {
  (w[pos + 1].to_int64() << 32) | (w[pos].to_int64() & 0xffffffffL)
}

///|
/// Links point outward. Mirror and every act on position only.
fn BusReader::map_clock(
  self : BusReader,
  w : Image,
  link : Int32,
  once : Bool,
) -> Bool {
  if link == 0 {
    return true
  }
  self.visits += 1
  guard self.map_clock(w, w[link], once) else { return false }
  let step = w[link + 1]
  let op = step.abs()
  let t = self.time
  match w[op] {
    15 | 16 => {
      let rate_num = rate_numerator(w, op)
      let rate_den = rate_denominator(w, op)
      retime(t, rate_num~, rate_den~)
      if once {
        self.speed *= rate_num
        self.span *= rate_den
      }
      true
    }
    17 => {
      let c = t.cycle(self.before)
      reflect_time(t, anchor=c)
      self.before = !self.before
      true
    }
    26 => {
      let c = t.cycle(self.before)
      let n = w[op + 5].to_int64()
      retime(t, rate_num=n, rate_den=n, offset=rotation(c, n), anchor=c)
      true
    }
    TAG_SHIFT => {
      let shift_num = image_score_i64(w, op + 5)
      let shift_den = image_score_i64(w, op + 7)
      subtract(t, shift_num, shift_den)
      if once {
        subtract(self.age, shift_num, shift_den)
      }
      true
    }
    TAG_LOOP_CYCLE => {
      let c = t.cycle(self.before)
      let start = w[op + 5].to_int64()
      let cycles = w[op + 6].to_int64()
      retime(
        t,
        rate_num=1L,
        rate_den=1L,
        offset=loop_offset(c, start, cycles),
        anchor=c,
      )
      true
    }
    TAG_SCRAMBLE => {
      let c = t.cycle(self.before)
      let slots = w[op + 5]
      let slot = uniform_slot_index(t, slots, self.before).to_int64()
      let seed = w[op + 6]
      let threshold = image_score_i64(w, op + 7).reinterpret_as_uint64()
      let n = slots.to_int64()
      let offset = scramble_slot_offset(
        cycle=c,
        slot~,
        slots=n,
        threshold~,
        seed~,
      )
      retime(t, rate_num=n, rate_den=n, offset~, anchor=c)
      true
    }
    20 => (t.cycle(self.before) % w[op + 6].to_int64() == 0L) == (step > 0)
    _ => abort("not a bus clock")
  }
}

///|
/// Sample one periodic shape on the exact phase grid. Resolve jumps
/// before conversion to Double, including the previous side of a mirror.
pub fn periodic_value(
  shape : Int32,
  num : Int64,
  den : Int64,
  before : Bool,
) -> Double {
  if shape == SQUARE {
    if before && num == 0L {
      return 1.0
    }
    return if num < den - num || (before && num == den - num) {
      0.0
    } else {
      1.0
    }
  }
  let phase = num.to_double() / den.to_double()
  match shape {
    SAW => if before && num == 0L { 1.0 } else { phase }
    ISAW => if before && num == 0L { 0.0 } else { 1.0 - phase }
    SINE => 0.5 + 0.5 * @trig.sine_of_turns(phase)
    COSINE => 0.5 + 0.5 * @trig.cosine_of_turns(phase)
    TRI => if phase < 0.5 { 2.0 * phase } else { 2.0 - 2.0 * phase }
    _ => abort("invalid periodic shape")
  }
}

///|
/// Only an overlay needs a call frame to restore sibling time. All other
/// notation selects a single child, including repeated Euclidean hits.
fn BusReader::provider(
  self : BusReader,
  w : Image,
  root : Int32,
  once : Bool,
) -> @control.ControlValue {
  let t = self.time
  for p = root {
    self.visits += 1
    match w[p] {
      0 => return @control.ControlValue::absent()
      7 =>
        return @control.ControlValue(
          image_score_i64(w, p + NUMBER_VALUE).reinterpret_as_double(),
        )
      9 => {
        let shape = w[p + SIGNAL_SHAPE]
        let value = if shape == RAMP {
          self.progress(
            image_score_i64(w, p + SIGNAL_RATE_NUM),
            image_score_i64(w, p + SIGNAL_RATE_DEN),
          )
        } else {
          retime(
            t,
            rate_num=image_score_i64(w, p + SIGNAL_RATE_NUM),
            rate_den=image_score_i64(w, p + SIGNAL_RATE_DEN),
          )
          periodic_value(shape, t.num, t.den, self.before)
        }
        let low = image_score_i64(w, p + SIGNAL_LOW).reinterpret_as_double()
        let high = image_score_i64(w, p + SIGNAL_HIGH).reinterpret_as_double()
        return @control.ControlValue(@control.interpolate(low, high, value))
      }
      12 => {
        let c = t.c
        let num = t.num
        let den = t.den
        let before = self.before
        let speed = self.speed
        let span = self.span
        for i = w[p + 1] - 1; i >= 0; i = i - 1 {
          t.mixed(c, num, den)
          self.before = before
          self.speed = speed
          self.span = span
          let v = self.provider(w, w[p + 4 + i], once)
          if !v.is_absent() {
            return v
          }
        }
        return @control.ControlValue::absent()
      }
      13 | 14 | 18 => {
        let i = enter_slot(t, w, p, self.before)
        if w[p] == TAG_EUCLID {
          guard w[p + 5 + i] != 0 else {
            return @control.ControlValue::absent()
          }
          continue w[p + 4]
        } else {
          continue w[p + 4 + i]
        }
      }
      15 | 16 => {
        let rate_num = rate_numerator(w, p)
        let rate_den = rate_denominator(w, p)
        retime(t, rate_num~, rate_den~)
        if once {
          self.speed *= rate_num
          self.span *= rate_den
        }
        continue w[p + 4]
      }
      17 => {
        let c = t.cycle(self.before)
        reflect_time(t, anchor=c)
        self.before = !self.before
        continue w[p + 4]
      }
      _ => abort("not a Mini control provider")
    }
  }
}

///|
/// Return the encoded control key set by `op` for `instrument_slot` (or `-1`
/// when `op` does not apply to this onset). It has either its one key, or two
/// words with a bit for each instrument it sets and then their keys in slot
/// order. So the cost does not depend on how many it sets, and it has no words
/// for the others.
fn op_key_for_instrument(
  w : Image,
  op : Int32,
  instrument_slot : Int32,
) -> Int32 {
  let keys = control_keys(w, op)
  if op + 4 + w[op + 1] + w[op + 2] == keys + 1 {
    let code = w[keys]
    let inst = @control.Control::encoded_instrument(code)
    return if inst < 0 || inst == instrument_slot { code } else { -1 }
  }
  if instrument_slot < 0 || instrument_slot >= 64 {
    return -1
  }
  let high = instrument_slot >= 32
  let set = if high { w[keys + 1] } else { w[keys] }
  let bit = 1 << (instrument_slot & 31)
  if (set & bit) == 0 {
    return -1
  }
  let before = (set & (bit - 1)).popcnt() +
    (if high { w[keys].popcnt() } else { 0 })
  w[keys + 2 + before]
}

///|
fn sets_key(w : Image, op : Int32, key : @control.Control) -> Bool {
  let slot = match key {
    OnsetParam(_, instrument=s) | FollowParam(_, instrument=s) => s
    _ => -1
  }
  op_key_for_instrument(w, op, slot) == key.encode()
}

///|
fn eval_control_op(
  reader : BusReader,
  w : Image,
  op : Int32,
  link : Int32,
  c : Int64,
  num : Int64,
  den : Int64,
  entry_tick : Int64,
  ticks : Int64,
) -> @control.ControlValue {
  let has_provider = control_has_provider(w[op + 1])
  let once = has_provider &&
    control_work_has_ramp(w[control_work(op, w[op + 2])])
  reader.time.mixed(c, num, den)
  if once {
    since(reader.age, reader.time, entry_tick, ticks)
    reader.speed = 1L
    reader.span = 1L
  }
  reader.before = false
  if !reader.map_clock(w, link, once) {
    return @control.ControlValue::absent()
  }
  if has_provider {
    reader.provider(w, w[op + CONTROL_PROVIDER], once)
  } else {
    @control.ControlValue(control_fixed_value(w, op))
  }
}

///|
fn image_read_mixed(
  reader : BusReader,
  w : Image,
  route : Int32,
  key : @control.Control,
  c : Int64,
  num : Int64,
  den : Int64,
  entry_tick : Int64,
  ticks : Int64,
) -> @control.ControlValue {
  let mut cursor = -route
  let mut value = @control.ControlValue::absent()
  while cursor != 0 {
    reader.visits += 1
    let op = w[cursor + 1]
    let link = w[cursor + 2]
    cursor = w[cursor]
    if !sets_key(w, op, key) {
      continue
    }
    let outer = eval_control_op(
      reader, w, op, link, c, num, den, entry_tick, ticks,
    )
    if outer.is_absent() {
      continue
    }
    value = match key.nesting() {
      Override => outer.or_else(value)
      Multiply => value.times(outer)
    }
  }
  value
}

///|
const SEEN_PAN : Int32 = 1

///|
const SEEN_BEGIN : Int32 = 2

///|
const SEEN_END : Int32 = 4

///|
let code_pan : Int32 = @control.Control::Pan.encode()

///|
let code_begin : Int32 = @control.Control::Begin.encode()

///|
let code_end : Int32 = @control.Control::End.encode()

///|
/// Reusable pull-based cursor that walks an onset's route chain once, yielding
/// each non-absent `(key_code, value)` relevant to `instrument_slot` followed
/// by any unseen `Pan` / `Begin` / `End` fallbacks.
struct ControlCursor {
  bus : BusReader
  mut row_index : Int32
  mut cursor : Int32
  mut instrument_slot : Int32
  mut seen_mask : Int32
  mut fallback_phase : Int32
  mut key_code : Int32
  mut value : @control.ControlValue
}

///|
pub fn control_cursor(bus : BusReader) -> ControlCursor {
  {
    bus,
    row_index: 0,
    cursor: 0,
    instrument_slot: -1,
    seen_mask: 0,
    fallback_phase: 3,
    key_code: -1,
    value: @control.ControlValue::absent(),
  }
}

///|
pub fn begin_controls(
  cursor : ControlCursor,
  query : ScoreQuery,
  index : Int32,
  instrument_slot~ : Int32,
) -> Unit {
  cursor.row_index = index
  cursor.cursor = -query.rows[index].route
  cursor.instrument_slot = instrument_slot
  cursor.seen_mask = 0
  cursor.fallback_phase = 0
  cursor.key_code = -1
  cursor.value = @control.ControlValue::absent()
}

///|
pub fn next_control(cursor : ControlCursor, query : ScoreQuery) -> Bool {
  let w = query.image
  let row = query.rows[cursor.row_index]
  let reader = cursor.bus
  while cursor.cursor != 0 {
    reader.visits += 1
    let p = cursor.cursor
    let op = w[p + 1]
    let link = w[p + 2]
    cursor.cursor = w[p]
    let code = op_key_for_instrument(w, op, cursor.instrument_slot)
    if code < 0 {
      continue
    }
    let outer = eval_control_op(
      reader,
      w,
      op,
      link,
      row.lo.c,
      row.lo.num,
      row.lo.den,
      query.entry_tick,
      query.ticks,
    )
    if outer.is_absent() {
      continue
    }
    if code == code_pan {
      cursor.seen_mask = cursor.seen_mask | SEEN_PAN
    } else if code == code_begin {
      cursor.seen_mask = cursor.seen_mask | SEEN_BEGIN
    } else if code == code_end {
      cursor.seen_mask = cursor.seen_mask | SEEN_END
    }
    cursor.key_code = code
    cursor.value = outer
    return true
  }
  while cursor.fallback_phase < 3 {
    let phase = cursor.fallback_phase
    cursor.fallback_phase = phase + 1
    if phase == 0 {
      if row.pan != 0 && (cursor.seen_mask & SEEN_PAN) == 0 {
        cursor.key_code = code_pan
        cursor.value = @control.ControlValue(row.pan.to_double())
        return true
      }
    } else if phase == 1 {
      if row.slice != 0 && (cursor.seen_mask & SEEN_BEGIN) == 0 {
        let step = w[row.slice + 5]
        cursor.key_code = code_begin
        cursor.value = @control.ControlValue(
          step.to_double() / w[row.slice + 4].to_double(),
        )
        return true
      }
    } else if row.slice != 0 && (cursor.seen_mask & SEEN_END) == 0 {
      let step = w[row.slice + 5] + 1
      cursor.key_code = code_end
      cursor.value = @control.ControlValue(
        step.to_double() / w[row.slice + 4].to_double(),
      )
      return true
    }
  }
  false
}

///|
pub fn control_key_code(cursor : ControlCursor) -> Int32 {
  cursor.key_code
}

///|
pub fn control_value(cursor : ControlCursor) -> @control.ControlValue {
  cursor.value
}
