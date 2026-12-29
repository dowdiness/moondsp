///|
/// A reusable snapshot of control values read from a score at one moment —
/// for a note's onset, a sounding voice's continuous follows, or an effect
/// place. Allocated once per voice, note row, or feed and reused on the audio
/// thread with zero steady-state allocations.
///
/// Indexing with `frame[key]` enforces the active schema and follow mask
/// automatically, so stale values left in the backing buffer from an earlier
/// voice or onset can never be read.
struct ControlFrame {
  values : FixedArray[@control.ControlValue]
  located : Position
  mut schema : ParamSchema
  mut active_lo : UInt64
  mut active_hi : UInt64
  mut is_masked : Bool
}

///|
/// Allocate a reusable control frame with room for at least the 23 built-in
/// controls (or `capacity` total slots when larger).
pub fn ControlFrame::ControlFrame(
  capacity~ : Int32 = score_controls.length(),
) -> ControlFrame {
  let size = capacity.max(score_controls.length())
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
/// Allocate a reusable control frame sized for `schema`.
pub fn ControlFrame::for_schema(schema : ParamSchema) -> ControlFrame {
  {
    values: FixedArray::make(schema.slot_count, @control.ControlValue::absent()),
    located: Position(),
    schema,
    active_lo: 0UL,
    active_hi: 0UL,
    is_masked: false,
  }
}

///|
/// Allocate a reusable control frame sized for any continuous follow reading.
pub fn ControlFrame::for_follows() -> ControlFrame {
  ControlFrame(capacity=FOLLOWER_MASK_BITS)
}

///|
/// The parameter schema active for the last reading held by this frame.
pub fn ControlFrame::schema(self : ControlFrame) -> ParamSchema {
  self.schema
}

///|
/// The material time `(c + num/den)` located by the most recent `read_follows`
/// call on this frame.
pub fn ControlFrame::material_time(self : ControlFrame) -> Double {
  let t = self.located
  t.c.to_double() + t.num.to_double() / t.den.to_double()
}

///|
/// Read the value of `key` in this frame, or `ControlValue::absent()` if `key`
/// is not part of the active schema or was not included in the active follow
/// reading.
#alias("_[_]")
pub fn ControlFrame::get(
  self : ControlFrame,
  key : @control.Control,
) -> @control.ControlValue {
  let slot = self.schema.slot_of(key)
  if slot < 0 || slot >= self.values.length() {
    return @control.ControlValue::absent()
  }
  if self.is_masked && !has_mask_bit(self.active_lo, self.active_hi, slot) {
    return @control.ControlValue::absent()
  }
  self.values[slot]
}

///|
/// Override `key` in this frame (for example, setting `Note`, `SampleNumber`,
/// `Duck`, or envelope adjustments at note dispatch).
#alias("_[_]=_")
pub fn ControlFrame::set(
  self : ControlFrame,
  key : @control.Control,
  value : @control.ControlValue,
) -> Unit {
  let slot = self.schema.slot_of(key)
  if slot < 0 || slot >= self.values.length() {
    return
  }
  self.values[slot] = value
  if self.is_masked && slot < FOLLOWER_MASK_BITS {
    if slot < 64 {
      self.active_lo = self.active_lo | (1UL << slot)
    } else {
      self.active_hi = self.active_hi | (1UL << (slot - 64))
    }
  }
}

///|
fn ControlFrame::clear_slots(self : ControlFrame, count : Int32) -> Unit {
  let absent = @control.ControlValue::absent()
  for slot in 0..<count {
    self.values[slot] = absent
  }
}

///|
fn ControlFrame::clear_masked_slots(
  self : ControlFrame,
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
/// Populate this frame with all controls active for the onset at `index`,
/// applying row defaults for absent `Pan`, `Begin`, and `End`.
pub fn ControlFrame::read_onset(
  self : ControlFrame,
  bus : BusReader,
  query : ScoreQuery,
  index : Int32,
  schema~ : ParamSchema = builtin_schema,
) -> Unit {
  guard schema.slot_count <= self.values.length() else {
    abort("control frame capacity is smaller than schema")
  }
  self.schema = schema
  self.is_masked = false
  self.active_lo = 0UL
  self.active_hi = 0UL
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
/// Clear only the `K` active follow slots (`O(K)` via `ctz` bit-walk), locate
/// `clock` once into this frame's `material_time`, and walk `follower`'s route
/// once (`O(R + K)`). Returns `true` if `follower` has any followed controls.
pub fn ControlFrame::read_follows(
  self : ControlFrame,
  follower : Follower,
  bus : BusReader,
  clock : @transport.Clock,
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
  self.schema = follower.schema
  self.active_lo = lo
  self.active_hi = hi
  self.is_masked = true
  self.clear_masked_slots(lo, hi)
  let t = self.located
  follower.locate(t, clock)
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
    lo,
    hi,
    self.values,
  )
  true
}

///|
/// Populate this frame with all sound controls active on `way` up to the next
/// effect place.
pub fn ControlFrame::read_place(
  self : ControlFrame,
  reader : PlaceReader,
  way : Int32,
) -> Unit {
  self.schema = builtin_schema
  self.is_masked = false
  self.active_lo = 0UL
  self.active_hi = 0UL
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
    self.values,
  )
}
