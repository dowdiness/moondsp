///|
/// One reader per playback thread. No score, event or voice retains it.
struct ControlReader {
  time : Position
  age : Position
  mut age_rate_num : Int64
  mut age_rate_den : Int64
  mut before : Bool
  mut visits : Int32
}

///|
pub fn control_reader() -> ControlReader {
  {
    time: Position(),
    age: Position(),
    age_rate_num: 1L,
    age_rate_den: 1L,
    before: false,
    visits: 0,
  }
}

///|
// Loop: both endpoints are ticks, or one is a whole onset and one a tick.
// Song: the position is already section-local, with zero entry offset.
fn since(age : Position, t : Position, tick : Int64, ticks : Int64) -> Unit {
  age.set_cycle(t.cycle, t.num, t.den)
  if tick != 0L {
    subtract(age, tick, ticks)
  }
}

///|
// Do not form the product of the age denominator and the path denominator.
fn ControlReader::ramp_progress(
  self : ControlReader,
  n : Int64,
  d : Int64,
) -> Double {
  let a = self.age
  let speed = self.age_rate_num * n
  let span = self.age_rate_den * d
  if a.cycle < 0L || (a.cycle == 0L && a.num == 0L) {
    return 0.0
  }
  if a.cycle >= span {
    return 1.0
  }
  let rest = span - a.cycle * speed
  if rest <= 0L ||
    (rest < speed && compare_slot(a.num, speed, a.den, rest) >= 0) {
    return 1.0
  }
  // The exact comparisons above leave a value strictly inside the ramp.
  // Convert the ratio once, without rounding the elapsed cycles first.
  let grid = a.den.to_double()
  let elapsed = a.cycle.to_double() * grid + a.num.to_double()
  (elapsed * speed.to_double() / (grid * span.to_double())).min(1.0)
}

///|
/// Links point outward. Mirror and every act on position only.
fn ControlReader::enter_clock(
  self : ControlReader,
  w : FixedArray[Int32],
  link : Int32,
  once : Bool,
) -> Bool {
  if link == 0 {
    return true
  }
  self.visits += 1
  guard self.enter_clock(w, w[link], once) else { return false }
  let step = w[link + 1]
  let op = step.abs()
  let t = self.time
  match w[op] {
    15 | 16 => {
      let rate_num = rate_numerator(w, op)
      let rate_den = rate_denominator(w, op)
      change_rate(t, rate_num~, rate_den~)
      if once {
        self.age_rate_num *= rate_num
        self.age_rate_den *= rate_den
      }
      true
    }
    17 => {
      let c = t.cycle_at(self.before)
      mirror(t, anchor=c)
      self.before = !self.before
      true
    }
    26 => {
      let c = t.cycle_at(self.before)
      let n = w[op + 5].to_int64()
      change_rate(t, rate_num=n, rate_den=n, offset=rotation(c, n), anchor=c)
      true
    }
    TAG_SHIFT => {
      let shift_num = score_i64(w, op + 5)
      let shift_den = score_i64(w, op + 7)
      subtract(t, shift_num, shift_den)
      if once {
        subtract(self.age, shift_num, shift_den)
      }
      true
    }
    TAG_LOOP_CYCLE => {
      let c = t.cycle_at(self.before)
      let start = w[op + 5].to_int64()
      let cycles = w[op + 6].to_int64()
      change_rate(
        t,
        rate_num=1L,
        rate_den=1L,
        offset=loop_offset(c, start, cycles),
        anchor=c,
      )
      true
    }
    TAG_SCRAMBLE => {
      let c = t.cycle_at(self.before)
      let slots = w[op + 5]
      let slot = uniform_slot_index(t, slots, self.before).to_int64()
      let seed = w[op + 6]
      let threshold = score_i64(w, op + 7).reinterpret_as_uint64()
      let n = slots.to_int64()
      let offset = scramble_slot_offset(
        cycle=c,
        slot~,
        slots=n,
        threshold~,
        seed~,
      )
      change_rate(t, rate_num=n, rate_den=n, offset~, anchor=c)
      true
    }
    20 => (t.cycle_at(self.before) % w[op + 6].to_int64() == 0L) == (step > 0)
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
fn ControlReader::value_of(
  self : ControlReader,
  w : FixedArray[Int32],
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
          score_i64(w, p + NUMBER_VALUE).reinterpret_as_double(),
        )
      9 => {
        let shape = w[p + SIGNAL_SHAPE]
        let value = if shape == RAMP {
          self.ramp_progress(
            score_i64(w, p + SIGNAL_RATE_NUM),
            score_i64(w, p + SIGNAL_RATE_DEN),
          )
        } else {
          change_rate(
            t,
            rate_num=score_i64(w, p + SIGNAL_RATE_NUM),
            rate_den=score_i64(w, p + SIGNAL_RATE_DEN),
          )
          periodic_value(shape, t.num, t.den, self.before)
        }
        let low = score_i64(w, p + SIGNAL_LOW).reinterpret_as_double()
        let high = score_i64(w, p + SIGNAL_HIGH).reinterpret_as_double()
        return @control.ControlValue(@control.interpolate(low, high, value))
      }
      12 => {
        let c = t.cycle
        let num = t.num
        let den = t.den
        let before = self.before
        let speed = self.age_rate_num
        let span = self.age_rate_den
        for i = w[p + 1] - 1; i >= 0; i = i - 1 {
          t.set_cycle(c, num, den)
          self.before = before
          self.age_rate_num = speed
          self.age_rate_den = span
          let v = self.value_of(w, w[p + 4 + i], once)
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
        change_rate(t, rate_num~, rate_den~)
        if once {
          self.age_rate_num *= rate_num
          self.age_rate_den *= rate_den
        }
        continue w[p + 4]
      }
      17 => {
        let c = t.cycle_at(self.before)
        mirror(t, anchor=c)
        self.before = !self.before
        continue w[p + 4]
      }
      _ => abort("not a Mini control provider")
    }
  }
}

///|
/// Return the encoded control key set by `op` for `instrument_slot` (or `-1`
/// when `op` does not apply to this onset, or stands for an effect). It has
/// either its one key, or two words with a bit for each instrument it sets and
/// then their keys in slot order. So the cost does not depend on how many it
/// sets, and it has no words for the others.
fn op_key_for_instrument(
  w : FixedArray[Int32],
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
/// A route is a chain of words by three: the next one outward, the control that
/// is set there, and the clock on which its value is read. An effect that
/// stands after a phrase is a mark in the chain. Instead of a control it has
/// the number of the effect, as `encode_place` writes it. Below 0: the word is
/// that of a control.
fn place_of(op : Int32) -> Int32 {
  -op - 1
}

///|
/// Whether a note that reads `key` stops at `op`. What is about sound after an
/// effect is about the whole.
fn ends_at(op : Int32, key : @control.Control) -> Bool {
  place_of(op) >= 0 && key.is_about_sound()
}

///|
/// The word of effect number `place`, from 0, in a route.
pub fn effect_word(place : Int32) -> Int32 {
  -place - 1
}

///|
/// The innermost effect on `route`, or -1. What stands there goes into it.
pub fn effect_on_route(w : FixedArray[Int32], route : Int32) -> Int32 {
  for p = -route; p != 0; p = w[p] {
    let place = place_of(w[p + 1])
    if place >= 0 {
      return place
    }
  }
  -1
}

///|
fn sets_key(w : FixedArray[Int32], op : Int32, key : @control.Control) -> Bool {
  let slot = match key {
    OnsetParam(_, instrument=s) | FollowParam(_, instrument=s) => s
    _ => -1
  }
  op_key_for_instrument(w, op, slot) == key.encode()
}

///|
fn read_control(
  reader : ControlReader,
  w : FixedArray[Int32],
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
  reader.time.set_cycle(c, num, den)
  if once {
    since(reader.age, reader.time, entry_tick, ticks)
    reader.age_rate_num = 1L
    reader.age_rate_den = 1L
  }
  reader.before = false
  if !reader.enter_clock(w, link, once) {
    return @control.ControlValue::absent()
  }
  if has_provider {
    reader.value_of(w, w[op + CONTROL_PROVIDER], once)
  } else {
    @control.ControlValue(control_fixed_value(w, op))
  }
}

///|
priv enum RouteReading {
  Onset
  Follow
  Place
}

///|
/// Resolve which flat buffer slot `encoded_key` writes to under `mode`, or `-1`
/// if this route step should be skipped.
fn slot_to_write(
  mode : RouteReading,
  schema : Schema,
  mask_lo : UInt64,
  mask_hi : UInt64,
  encoded_key : Int32,
  passed_effect : Bool,
) -> Int32 {
  match mode {
    Onset =>
      if passed_effect && @control.Control::is_encoded_about_sound(encoded_key) {
        -1
      } else {
        schema.slot_of_encoded(encoded_key)
      }
    Follow =>
      if passed_effect && @control.Control::is_encoded_about_sound(encoded_key) {
        -1
      } else {
        let slot = schema.slot_of_encoded(encoded_key)
        if has_mask_bit(mask_lo, mask_hi, slot) {
          slot
        } else {
          -1
        }
      }
    Place =>
      if @control.Control::is_encoded_about_sound(encoded_key) {
        encoded_key
      } else {
        -1
      }
  }
}

///|
/// Single canonical inside-out route traversal kernel shared by onset, follow,
/// and effect-place reads. All walk state lives on the stack (zero retention).
fn read_route(
  bus : ControlReader,
  image : FixedArray[Int32],
  first_link : Int32,
  mode : RouteReading,
  c : Int64,
  num : Int64,
  den : Int64,
  entry_tick : Int64,
  ticks : Int64,
  instrument_slot : Int32,
  schema : Schema,
  mask_lo : UInt64,
  mask_hi : UInt64,
  values : FixedArray[@control.ControlValue],
) -> Unit {
  let mut route_link = first_link
  let mut passed_effect = false
  while route_link != 0 {
    bus.visits += 1
    let control_op = image[route_link + 1]
    let clock_link = image[route_link + 2]
    route_link = image[route_link]
    if place_of(control_op) >= 0 {
      match mode {
        Place => break
        Follow =>
          if !has_non_sound_bit(mask_lo, mask_hi) {
            break
          } else {
            passed_effect = true
            continue
          }
        Onset => {
          passed_effect = true
          continue
        }
      }
    }
    let encoded_key = op_key_for_instrument(image, control_op, instrument_slot)
    if encoded_key < 0 {
      continue
    }
    let slot = slot_to_write(
      mode, schema, mask_lo, mask_hi, encoded_key, passed_effect,
    )
    if slot < 0 {
      continue
    }
    let outer = read_control(
      bus, image, control_op, clock_link, c, num, den, entry_tick, ticks,
    )
    if !outer.is_absent() {
      values[slot] = @control.Control::apply_encoded(
        encoded_key,
        current=values[slot],
        outer~,
      )
    }
  }
}

///|
/// The effect that the onset goes into, or -1.
pub fn effect_of(query : ScoreQuery, index : Int32) -> Int32 {
  effect_on_route(query.image, query.notes[index].route)
}
