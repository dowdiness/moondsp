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
  mut active_builtin : UInt64
  mut active_follow_lo : UInt64
  mut active_follow_hi : UInt64
  mut is_masked : Bool
}

///|
/// Allocate a reusable control snapshot. Defaults to enough dense slots for
/// all built-in controls plus all continuously followed user controls; pass
/// `slots` to size for a specific schema.
pub fn Controls::Controls(
  slots~ : Int32 = score_controls.length() + MAX_FOLLOW_SLOTS,
) -> Controls {
  let size = slots.max(score_controls.length())
  {
    values: FixedArray::make(size, @control.ControlValue::absent()),
    located: Position(),
    schema: builtin_schema,
    active_builtin: 0UL,
    active_follow_lo: 0UL,
    active_follow_hi: 0UL,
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
  t.c.to_double() + t.num.to_double() / t.den.to_double()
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
  if self.is_masked &&
    !has_mask_bit(
      self.active_builtin,
      self.active_follow_lo,
      self.active_follow_hi,
      self.schema.bit_of_slot(slot),
    ) {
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
  if self.is_masked {
    let bit = self.schema.bit_of_slot(slot)
    if bit >= 0 && bit < FOLLOWER_MASK_BITS {
      if bit < 64 {
        self.active_builtin = self.active_builtin | (1UL << bit)
      } else if bit < 128 {
        self.active_follow_lo = self.active_follow_lo | (1UL << (bit - 64))
      } else {
        self.active_follow_hi = self.active_follow_hi | (1UL << (bit - 128))
      }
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
        if self.is_masked &&
          !has_mask_bit(
            self.active_builtin,
            self.active_follow_lo,
            self.active_follow_hi,
            self.schema.bit_of_slot(i),
          ) {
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
  builtin_keys : UInt64,
  follow_lo : UInt64,
  follow_hi : UInt64,
) -> Unit {
  let absent = @control.ControlValue::absent()
  let base = score_controls.length()
  let mut rem_builtin = builtin_keys
  while rem_builtin != 0UL {
    let bit = rem_builtin.ctz()
    self.values[bit] = absent
    rem_builtin = rem_builtin & (rem_builtin - 1UL)
  }
  let mut rem_lo = follow_lo
  while rem_lo != 0UL {
    let bit = rem_lo.ctz()
    self.values[base + bit] = absent
    rem_lo = rem_lo & (rem_lo - 1UL)
  }
  let mut rem_hi = follow_hi
  while rem_hi != 0UL {
    let bit = rem_hi.ctz()
    self.values[base + 64 + bit] = absent
    rem_hi = rem_hi & (rem_hi - 1UL)
  }
}

///|
/// Populate `self` with all controls active for the onset at `index`, applying
/// row defaults for absent `Pan`, `Begin`, and `End`.
pub fn Controls::read_onset(
  self : Controls,
  bus : BusReader,
  query : ScoreQuery,
  index : Int32,
  schema~ : Schema = builtin_schema,
) -> Unit {
  guard schema.slot_count <= self.values.length() else {
    abort("controls buffer is smaller than schema")
  }
  self.schema = schema
  self.is_masked = false
  self.active_builtin = 0UL
  self.active_follow_lo = 0UL
  self.active_follow_hi = 0UL
  self.clear_slots(schema.slot_count)
  let { lo, route, .. } = query.rows[index]
  walk_route(
    bus,
    query.image,
    -route,
    Onset,
    lo.c,
    lo.num,
    lo.den,
    query.entry_tick,
    query.ticks,
    schema.instrument,
    schema,
    0UL,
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
  bus : BusReader,
  tick : Int64,
) -> Bool {
  let builtin_keys = follower.builtin_keys
  let follow_lo = follower.follow_lo
  let follow_hi = follower.follow_hi
  if (builtin_keys | follow_lo | follow_hi) == 0UL {
    self.schema = builtin_schema
    self.active_builtin = 0UL
    self.active_follow_lo = 0UL
    self.active_follow_hi = 0UL
    self.is_masked = true
    return false
  }
  guard follower.schema.slot_count <= self.values.length() else {
    abort("controls buffer is smaller than follower schema")
  }
  self.schema = follower.schema
  self.active_builtin = builtin_keys
  self.active_follow_lo = follow_lo
  self.active_follow_hi = follow_hi
  self.is_masked = true
  self.clear_masked_slots(builtin_keys, follow_lo, follow_hi)
  let t = self.located
  follower.locate(t, tick)
  walk_route(
    bus,
    follower.image,
    -follower.route,
    Follow,
    t.c,
    t.num,
    t.den,
    follower.entry,
    follower.ticks,
    follower.schema.instrument,
    follower.schema,
    builtin_keys,
    follow_lo,
    follow_hi,
    self.values,
  )
  true
}

///|
/// Populate `self` with all sound controls active on `way` up to the next
/// effect place.
pub fn Controls::read_place(
  self : Controls,
  reader : PlaceReader,
  way : Int32,
) -> Unit {
  self.schema = builtin_schema
  self.is_masked = false
  self.active_builtin = 0UL
  self.active_follow_lo = 0UL
  self.active_follow_hi = 0UL
  self.clear_slots(score_controls.length())
  let { program, bus, time, .. } = reader
  walk_route(
    bus,
    program.image,
    program.image[way],
    Place,
    time.c,
    time.num,
    time.den,
    reader.entry_tick,
    reader.ticks,
    -1,
    builtin_schema,
    0UL,
    0UL,
    0UL,
    self.values,
  )
}
