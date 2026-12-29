///|
/// One reader per playback thread. No score, event or voice retains it.
struct BusReader {
  time : Position
  age : Position
  located : Position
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
    located: Position(),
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
/// when `op` does not apply to this onset, or stands for an effect). It has either its one key, or two
/// words with a bit for each instrument it sets and then their keys in slot
/// order. So the cost does not depend on how many it sets, and it has no words
/// for the others.
fn op_key_for_instrument(
  w : Image,
  op : Int32,
  instrument_slot : Int32,
) -> Int32 {
  guard place_of(op) < 0 else { return -1 }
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
/// A route is a chain of words by three: the next one outward, the control that is set
/// there, and the clock on which its value is read. An effect that stands after a phrase
/// is a mark in the chain. Instead of a control it has the number of the effect, as
/// `encode_place` writes it. Below 0: the word is that of a control.
fn place_of(op : Int32) -> Int32 {
  -op - 1
}

///|
/// Whether a note that reads `key` stops at `op`. What is about sound after an effect is
/// about the whole.
fn ends_at(op : Int32, key : @control.Control) -> Bool {
  place_of(op) >= 0 && key.is_about_sound()
}

///|
/// The word of effect number `place`, from 0, in a route.
pub fn encode_place(place : Int32) -> Int32 {
  -place - 1
}

///|
/// The innermost effect on `route`, or -1. What stands there goes into it.
pub fn route_place(w : FixedArray[Int32], route : Int32) -> Int32 {
  image_route_place(Local(w), route)
}

///|
fn image_route_place(w : Image, route : Int32) -> Int32 {
  for p = -route; p != 0; p = w[p] {
    let place = place_of(w[p + 1])
    if place >= 0 {
      return place
    }
  }
  -1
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
priv enum WalkKind {
  WalkOnset
  WalkFollow
  WalkPlace
}

///|
/// Material time `(c + num/den)` located by the most recent
/// `read_followed_controls` call on `bus`.
pub fn located_time(bus : BusReader) -> Double {
  let t = bus.located
  t.c.to_double() + t.num.to_double() / t.den.to_double()
}

///|
/// Single canonical inside-out route traversal kernel shared by onset, follow,
/// and effect-place reads. All walk state lives on the stack (zero retention).
fn walk_route(
  bus : BusReader,
  w : Image,
  start_link : Int32,
  kind : WalkKind,
  c : Int64,
  num : Int64,
  den : Int64,
  entry_tick : Int64,
  ticks : Int64,
  instrument_slot : Int32,
  schema : ParamSchema,
  mask_lo : UInt64,
  mask_hi : UInt64,
  values : FixedArray[@control.ControlValue],
) -> Unit {
  let mut link = start_link
  let mut has_passed = false
  while link != 0 {
    bus.visits += 1
    let op = w[link + 1]
    let clock = w[link + 2]
    link = w[link]
    if place_of(op) >= 0 {
      match kind {
        WalkPlace => break
        WalkFollow =>
          if (mask_lo & sound_control_mask.lnot()) == 0UL && mask_hi == 0UL {
            break
          } else {
            has_passed = true
            continue
          }
        WalkOnset => {
          has_passed = true
          continue
        }
      }
    }
    let code = op_key_for_instrument(w, op, instrument_slot)
    if code < 0 {
      continue
    }
    let slot = match kind {
      WalkOnset =>
        if has_passed && @control.Control::is_encoded_about_sound(code) {
          -1
        } else {
          schema_slot_of_encoded(schema, code)
        }
      WalkFollow =>
        if has_passed && @control.Control::is_encoded_about_sound(code) {
          -1
        } else {
          let s = schema_slot_of_encoded(schema, code)
          if has_mask_bit(mask_lo, mask_hi, s) {
            s
          } else {
            -1
          }
        }
      WalkPlace =>
        if @control.Control::is_encoded_about_sound(code) {
          code
        } else {
          -1
        }
    }
    if slot < 0 {
      continue
    }
    let outer = eval_control_op(
      bus, w, op, clock, c, num, den, entry_tick, ticks,
    )
    if !outer.is_absent() {
      values[slot] = @control.Control::apply_encoded(
        code,
        current=values[slot],
        outer~,
      )
    }
  }
}

///|
/// Populate `values[0 ..< schema_slot_count(schema)]` with all controls active
/// for the onset at `index`, applying row defaults for absent `Pan`, `Begin`,
/// and `End`.
pub fn read_onset_controls(
  bus : BusReader,
  query : ScoreQuery,
  index : Int32,
  values : FixedArray[@control.ControlValue],
  schema~ : ParamSchema,
  instrument_slot~ : Int32,
) -> Unit {
  let absent = @control.ControlValue::absent()
  let slot_count = schema_slot_count(schema)
  for j in 0..<slot_count {
    values[j] = absent
  }
  let { lo, route, .. } = query.rows[index]
  walk_route(
    bus,
    query.image,
    -route,
    WalkOnset,
    lo.c,
    lo.num,
    lo.den,
    query.entry_tick,
    query.ticks,
    instrument_slot,
    schema,
    0UL,
    0UL,
    values,
  )
  let pan_idx = @control.Control::Pan.encode()
  if values[pan_idx].is_absent() {
    values[pan_idx] = default_pan(query, index)
  }
  let begin_idx = @control.Control::Begin.encode()
  if values[begin_idx].is_absent() {
    values[begin_idx] = default_begin(query, index)
  }
  let end_idx = @control.Control::End.encode()
  if values[end_idx].is_absent() {
    values[end_idx] = default_end(query, index)
  }
}

///|
/// The effect that the onset goes into, or -1.
pub fn place(query : ScoreQuery, index : Int32) -> Int32 {
  image_route_place(query.image, query.rows[index].route)
}
