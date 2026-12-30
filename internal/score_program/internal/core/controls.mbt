///|
/// A reusable snapshot of control values read from a score at one moment —
/// for a note's onset, a sounding voice's continuous follows, or an effect
/// place. Allocated once and reused on the audio thread with zero allocations.
///
/// Indexing with `controls[key]` enforces the active schema and follow mask
/// automatically, so stale values left from an earlier voice can never be read.
struct Controls {
  values : FixedArray[@control.ControlValue]
  located : Position
  mut schema : Schema
  mut active_lo : UInt64
  mut active_hi : UInt64
  mut is_masked : Bool
}

///|
/// Allocate a reusable control snapshot. Defaults to enough slots for all
/// continuously followed controls; pass `slots` to size for a specific schema.
pub fn Controls::Controls(slots~ : Int32 = FOLLOWER_MASK_BITS) -> Controls {
  let size = slots.max(score_controls.length())
  {
    values: FixedArray::make(size, @control.ControlValue::absent()),
    located: Position(),
    schema: builtin_schema,
    active_lo: 0UL,
    active_hi: 0UL,
    is_masked: false,
  }
}

///|
pub impl Default for Controls with fn default() -> Controls {
  Controls()
}

///|
pub fn Controls::schema(self : Controls) -> Schema {
  self.schema
}

///|
/// The material time `(c + num/den)` located by the most recent `read_follow`.
pub fn Controls::time(self : Controls) -> Double {
  let t = self.located
  t.cycle.to_double() + t.num.to_double() / t.den.to_double()
}

///|
#alias("_[_]")
pub fn Controls::get(
  self : Controls,
  key : @control.Control,
) -> @control.ControlValue {
  let slot = self.schema.slot(key)
  if slot < 0 || slot >= self.values.length() {
    return @control.ControlValue::absent()
  }
  if self.is_masked && !has_mask_bit(self.active_lo, self.active_hi, slot) {
    return @control.ControlValue::absent()
  }
  self.values[slot]
}

///|
/// Override `key` in this snapshot with `value` (passing `NaN` clears it).
#alias("_[_]=_")
pub fn Controls::set(
  self : Controls,
  key : @control.Control,
  value : Double,
) -> Unit {
  let slot = self.schema.slot(key)
  if slot < 0 || slot >= self.values.length() {
    return
  }
  self.values[slot] = @control.ControlValue(value)
  if self.is_masked && slot < FOLLOWER_MASK_BITS {
    if slot < 64 {
      self.active_lo = self.active_lo | (1UL << slot)
    } else {
      self.active_hi = self.active_hi | (1UL << (slot - 64))
    }
  }
}

///|
/// Iterate over all present `(control, value)` pairs in slot order, respecting
/// the active schema and follow mask. Intended for diagnostics, tests, and UI
/// rather than the audio render loop.
pub fn Controls::iter2(self : Controls) -> Iter2[@control.Control, Double] {
  let keys = self.schema.keys
  let limit = keys.length().min(self.values.length())
  let mut slot = 0
  Iter2(
    Iter(() => {
      while slot < limit {
        let i = slot
        slot += 1
        if self.is_masked && !has_mask_bit(self.active_lo, self.active_hi, i) {
          continue
        }
        let value = self.values[i]
        if !value.is_absent() {
          return Some((keys[i], value.unwrap_or(0.0)))
        }
      }
      None
    }),
  )
}

///|
pub impl Show for Controls with fn output(self, logger) {
  logger.write_string("{")
  let mut first = true
  for key, value in self {
    if !first {
      logger.write_string(", ")
    }
    first = false
    logger.write_string(key.name())
    logger.write_string(": ")
    logger.write_object(value)
  }
  logger.write_string("}")
}

///|
fn Controls::clear_slots(self : Controls, count : Int32) -> Unit {
  let absent = @control.ControlValue::absent()
  for slot in 0..<count {
    self.values[slot] = absent
  }
}

///|
fn Controls::clear_masked_slots(
  self : Controls,
  lo : UInt64,
  hi : UInt64,
) -> Unit {
  let absent = @control.ControlValue::absent()
  let mut remaining_lo = lo
  while remaining_lo != 0UL {
    let bit = remaining_lo.ctz()
    self.values[bit] = absent
    remaining_lo = remaining_lo & (remaining_lo - 1UL)
  }
  let mut remaining_hi = hi
  while remaining_hi != 0UL {
    let bit = remaining_hi.ctz()
    self.values[64 + bit] = absent
    remaining_hi = remaining_hi & (remaining_hi - 1UL)
  }
}

///|
/// Populate `self` with all controls active for the onset at `index`, applying
/// row defaults for absent `Pan`, `Begin`, and `End`.
pub fn Controls::read_onset(
  self : Controls,
  bus : ControlReader,
  query : ScoreQuery,
  index : Int32,
  schema~ : Schema = builtin_schema,
) -> Unit {
  guard schema.slot_count <= self.values.length() else {
    abort("controls buffer is smaller than schema")
  }
  self.schema = schema
  self.is_masked = false
  self.active_lo = 0UL
  self.active_hi = 0UL
  self.clear_slots(schema.slot_count)
  let { seen_from: lo, route, .. } = query.notes[index]
  read_route(
    bus,
    query.image,
    -route,
    Onset,
    lo.cycle,
    lo.num,
    lo.den,
    query.entry_tick,
    query.ticks,
    schema.instrument,
    schema,
    0UL,
    0UL,
    self.values,
  )
  let pan_slot = @control.Control::Pan.encode()
  if self.values[pan_slot].is_absent() {
    self.values[pan_slot] = default_pan(query, index)
  }
  let begin_slot = @control.Control::Begin.encode()
  if self.values[begin_slot].is_absent() {
    self.values[begin_slot] = default_begin(query, index)
  }
  let end_slot = @control.Control::End.encode()
  if self.values[end_slot].is_absent() {
    self.values[end_slot] = default_end(query, index)
  }
}

///|
/// Clear only the `K` active follow slots (`O(K)` via `ctz`), locate `clock`
/// once into `self.time()`, and walk `follower`'s route once (`O(R + K)`).
/// Returns `true` if `follower` has any followed controls.
pub fn Controls::read_follow(
  self : Controls,
  follower : Follower,
  bus : ControlReader,
  tick : Int64,
) -> Bool {
  let lo = follower.keys_lo
  let hi = follower.keys_hi
  if (lo | hi) == 0UL {
    self.schema = builtin_schema
    self.active_lo = 0UL
    self.active_hi = 0UL
    self.is_masked = true
    return false
  }
  guard follower.schema.slot_count <= self.values.length() else {
    abort("controls buffer is smaller than follower schema")
  }
  self.schema = follower.schema
  self.active_lo = lo
  self.active_hi = hi
  self.is_masked = true
  self.clear_masked_slots(lo, hi)
  let t = self.located
  follower.locate(t, tick)
  read_route(
    bus,
    follower.image,
    -follower.route,
    Follow,
    t.cycle,
    t.num,
    t.den,
    follower.entry_tick,
    follower.ticks,
    follower.schema.instrument,
    follower.schema,
    lo,
    hi,
    self.values,
  )
  true
}

///|
/// Populate `self` with all sound controls active on `way` up to the next
/// effect place.
pub fn Controls::read_place(
  self : Controls,
  reader : EffectReader,
  way : Int32,
) -> Unit {
  self.schema = builtin_schema
  self.is_masked = false
  self.active_lo = 0UL
  self.active_hi = 0UL
  self.clear_slots(score_controls.length())
  let { program, bus, time, .. } = reader
  read_route(
    bus,
    program.image,
    program.image[way],
    Place,
    time.cycle,
    time.num,
    time.den,
    reader.entry_tick,
    reader.ticks,
    -1,
    builtin_schema,
    0UL,
    0UL,
    self.values,
  )
}
