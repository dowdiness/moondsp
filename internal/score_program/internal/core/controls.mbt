///|
/// The values of controls at one moment, read from a score for a note that starts, for one
/// that sounds, or for an effect. It is made once and then used again.
///
/// `controls[key]` is absent for what was not read this time, so a value that an earlier
/// note left behind can never be taken for one of this note.
struct Controls {
  values : FixedArray[@control.ControlValue]
  time : Position
  mut schema : Schema
  /// What was read, if that was not everything.
  followed : ControlSet
  mut has_only_followed : Bool
}

///|
/// Allocate a reusable control snapshot. Defaults to enough slots for all
/// continuously followed controls; pass `slots` to size for a specific schema.
pub fn Controls::Controls(
  slots~ : Int32 = score_controls.length() + @control.MAX_FOLLOW_PARAMS,
) -> Controls {
  let size = slots.max(score_controls.length())
  {
    values: FixedArray::make(size, @control.ControlValue::absent()),
    time: Position(),
    schema: builtin_schema,
    followed: ControlSet(),
    has_only_followed: false,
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
/// The cycle on the clock of the section at which `read_follow` last read it.
pub fn Controls::time(self : Controls) -> Double {
  let { cycle, num, den, } = self.time
  cycle.to_double() + num.to_double() / den.to_double()
}

///|
#alias("_[_]")
pub fn Controls::get(
  self : Controls,
  key : @control.Control,
) -> @control.ControlValue {
  guard self.schema.slot(key) is Some(slot) && self.has(slot) else {
    return @control.ControlValue::absent()
  }
  self.values[slot]
}

///|
fn Controls::has(self : Controls, slot : Int32) -> Bool {
  slot < self.values.length() &&
  (!self.has_only_followed || self.followed.contains(slot))
}

///|
/// Override `key` in this snapshot with `value` (passing `NaN` clears it).
#alias("_[_]=_")
pub fn Controls::set(
  self : Controls,
  key : @control.Control,
  value : Double,
) -> Unit {
  guard self.schema.slot(key) is Some(slot) && slot < self.values.length() else {
    return
  }
  self.values[slot] = @control.ControlValue(value)
  if self.has_only_followed && slot < CONTROL_SET_LIMIT {
    self.followed.add(slot)
  }
}

///|
/// All controls that are present, with their values, in the order of their slots. It
/// allocates, so it is for tests and for showing them.
pub fn Controls::iter2(self : Controls) -> Iter2[@control.Control, Double] {
  let keys = self.schema.keys
  let limit = keys.length().min(self.values.length())
  let mut slot = 0
  Iter2(
    Iter(() => {
      while slot < limit {
        let i = slot
        slot += 1
        if !self.has(i) {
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
/// Begin to read everything that `schema` has.
fn Controls::clear(self : Controls, schema : Schema) -> Unit {
  guard schema.slot_count <= self.values.length() else {
    abort("controls buffer is smaller than schema")
  }
  self.schema = schema
  self.has_only_followed = false
  let absent = @control.ControlValue::absent()
  for slot in 0..<schema.slot_count {
    self.values[slot] = absent
  }
}

///|
/// Take `value` for `key` if the score did not set it.
fn Controls::set_default(
  self : Controls,
  key : @control.Control,
  value : Double,
) -> Unit {
  let slot = key.encode()
  if self.values[slot].is_absent() {
    self.values[slot] = @control.ControlValue(value)
  }
}

///|
/// Read what is set for note `i`, which starts, on the instrument of `schema`. A `.jux`
/// and a `.slice` say what the side and the piece are if the text does not.
pub fn Controls::read_onset(
  self : Controls,
  reader : ControlReader,
  query : ScoreQuery,
  i : Int32,
  schema~ : Schema = builtin_schema,
) -> Unit {
  self.clear(schema)
  let { image, entry_tick, ticks, .. } = query
  let { seen_from, route, pan, slice, .. } = query.notes[i]
  reader.read_route(
    image,
    route.innermost(),
    Onset,
    seen_from,
    entry_tick,
    ticks,
    schema,
    no_controls,
    self.values,
  )
  if pan != 0 {
    self.set_default(Pan, pan.to_double())
  }
  if slice is Some(slice) {
    let index = slice.slice_index(image)
    let count = slice.slice_count(image).to_double()
    self.set_default(Begin, index.to_double() / count)
    self.set_default(End, (index + 1).to_double() / count)
  }
}

///|
/// Read what `follower` follows at `tick`. False if that is nothing. It costs only what
/// is followed, not what the instrument has.
pub fn Controls::read_follow(
  self : Controls,
  follower : Follower,
  reader : ControlReader,
  tick : Int64,
) -> Bool {
  let { image, route, schema, followed, entry_tick, ticks, .. } = follower
  guard schema.slot_count <= self.values.length() else {
    abort("controls buffer is smaller than follower schema")
  }
  self.schema = schema
  self.has_only_followed = true
  self.followed.copy_from(followed)
  if followed.is_empty() {
    return false
  }
  followed.clear_values(self.values)
  follower.locate(self.time, tick)
  reader.read_route(
    image,
    route.innermost(),
    Follow,
    self.time,
    entry_tick,
    ticks,
    schema,
    followed,
    self.values,
  )
  true
}

///|
/// Read what is set about sound outside of `mark`, up to the next effect.
pub fn Controls::read_effect(
  self : Controls,
  reader : EffectReader,
  mark : Int32,
) -> Unit {
  self.clear(builtin_schema)
  let { program: { image, ticks, .. }, reader, time, .. } = reader
  reader.read_route(
    image,
    RouteStep(mark).outward(image),
    Effect,
    time,
    0L,
    ticks,
    builtin_schema,
    no_controls,
    self.values,
  )
}
