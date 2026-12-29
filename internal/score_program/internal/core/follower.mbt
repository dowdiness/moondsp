///|
/// One reusable binding per voice or pending onset. The clock is copied,
/// never borrowed from the current query or a reusable entry table.
///
/// Inline `UInt64` mask words avoid WasmGC 2-field `#valtype` struct boxing:
/// - `keys_lo` bits `0 ..< 23`: built-in controls (`Control::encode()`)
/// - `keys_lo` bits `23 ..< 64`: dense `FollowParam` slots `0 ..< 41`
/// - `keys_hi` bits `0 ..< 64`: dense `FollowParam` slots `41 ..< 105`
struct Follower {
  mut image : Image
  mut route : Int32
  mut placement : Int32
  mut lap : Int64
  mut entry : Int64
  mut ticks : Int64
  mut keys_lo : UInt64
  mut keys_hi : UInt64
  mut schema : ParamSchema
  mut work : Int32
}

///|
let sound_control_mask : UInt64 = {
  let mut mask = 0UL
  for c in score_controls {
    if c.is_about_sound() {
      mask = mask | (1UL << c.encode())
    }
  }
  mask
}

///|
pub fn follower() -> Follower {
  {
    image: no_image,
    route: 0,
    placement: 0,
    lap: 0L,
    entry: 0L,
    ticks: 1L,
    keys_lo: 0UL,
    keys_hi: 0UL,
    schema: empty_schema,
    work: 0,
  }
}

///|
pub fn retire(f : Follower) -> Unit {
  f.image = no_image
  f.keys_lo = 0UL
  f.keys_hi = 0UL
  f.schema = empty_schema
  f.work = 0
}

///|
pub fn retains(f : Follower, p : Program) -> Bool {
  physical_equal(f.image, p.image)
}

///|
pub fn transfer(source : Follower, target : Follower) -> Unit {
  target.image = source.image
  target.route = source.route
  target.placement = source.placement
  target.lap = source.lap
  target.entry = source.entry
  target.ticks = source.ticks
  target.keys_lo = source.keys_lo
  target.keys_hi = source.keys_hi
  target.schema = source.schema
  target.work = source.work
  retire(source)
}

///|
fn has_mask_bit(lo : UInt64, hi : UInt64, bit : Int32) -> Bool {
  if bit < 0 || bit >= FOLLOWER_MASK_BITS {
    false
  } else if bit < 64 {
    (lo & (1UL << bit)) != 0UL
  } else {
    (hi & (1UL << (bit - 64))) != 0UL
  }
}

///|
pub fn follower_work(f : Follower) -> Int32 {
  f.work
}

///|
/// Single-pass follow planner: identifies all dynamic keys in `keys` on `route`
/// (excluding keys shadowed by a static outer `Override`) and computes the exact
/// worst-case `WalkFollow` visit count (`O(R + K)`).
fn plan_follows(
  out : Follower,
  w : Image,
  route : Int32,
  keys : ReadOnlyArray[@control.Control],
  schema : ParamSchema,
) -> Unit {
  let mut cand_lo = 0UL
  let mut cand_hi = 0UL
  for i in 0..<keys.length() {
    let key = keys[i]
    if !key.follows() {
      continue
    }
    let bit = schema_follow_bit(schema, key)
    guard bit >= 0 && bit < FOLLOWER_MASK_BITS else {
      abort("follow key not in schema or exceeds 128-bit follower mask")
    }
    if bit < 64 {
      cand_lo = cand_lo | (1UL << bit)
    } else {
      cand_hi = cand_hi | (1UL << (bit - 64))
    }
  }
  if (cand_lo | cand_hi) == 0UL {
    out.keys_lo = 0UL
    out.keys_hi = 0UL
    out.schema = empty_schema
    out.work = 0
    return
  }
  let gain_code = @control.Control::Gain.encode()
  let gate_ratio_code = @control.Control::GateRatio.encode()
  // Pass 1: find which candidate keys are dynamic on this route.
  // A scalar inside `.every` still switches at the branch boundary; ordinary
  // rate changes and mirrors alone cannot make a scalar vary.
  let mut dyn_lo = 0UL
  let mut dyn_hi = 0UL
  let mut has_passed = false
  let cand_has_non_sound = (cand_lo & sound_control_mask.lnot()) != 0UL ||
    cand_hi != 0UL
  for p = -route; p != 0; p = w[p] {
    let op = w[p + 1]
    if place_of(op) >= 0 {
      if !cand_has_non_sound {
        break
      }
      has_passed = true
      continue
    }
    let code = op_key_for_instrument(w, op, schema.instrument)
    if code < 0 ||
      (has_passed && @control.Control::is_encoded_about_sound(code)) {
      continue
    }
    let bit = schema_slot_of_encoded(schema, code)
    if !has_mask_bit(cand_lo, cand_hi, bit) {
      continue
    }
    let mut gated = false
    for link = w[p + 2]; link != 0; link = w[link] {
      if w[w[link + 1].abs()] == 20 {
        gated = true
      }
    }
    let has_provider = w[op] == TAG_CONTROL && control_has_provider(w[op + 1])
    if gated || has_provider {
      if bit < 64 {
        dyn_lo = dyn_lo | (1UL << bit)
      } else {
        dyn_hi = dyn_hi | (1UL << (bit - 64))
      }
    } else if code != gain_code && code != gate_ratio_code {
      if bit < 64 {
        dyn_lo = dyn_lo & (1UL << bit).lnot()
      } else {
        dyn_hi = dyn_hi & (1UL << (bit - 64)).lnot()
      }
    }
  }
  if (dyn_lo | dyn_hi) == 0UL {
    out.keys_lo = 0UL
    out.keys_hi = 0UL
    out.schema = empty_schema
    out.work = 0
    return
  }
  // Pass 2: compute exact worst-case visit count of WalkFollow for (dyn_lo, dyn_hi).
  let mut work = 0
  let mut passed = false
  let dyn_has_non_sound = (dyn_lo & sound_control_mask.lnot()) != 0UL ||
    dyn_hi != 0UL
  for p = -route; p != 0; p = w[p] {
    work += 1
    let op = w[p + 1]
    if place_of(op) >= 0 {
      if !dyn_has_non_sound {
        break
      }
      passed = true
      continue
    }
    let code = op_key_for_instrument(w, op, schema.instrument)
    if code < 0 || (passed && @control.Control::is_encoded_about_sound(code)) {
      continue
    }
    let bit = schema_slot_of_encoded(schema, code)
    if !has_mask_bit(dyn_lo, dyn_hi, bit) {
      continue
    }
    for link = w[p + 2]; link != 0; link = w[link] {
      work += 1
    }
    if w[op] == TAG_CONTROL && control_has_provider(w[op + 1]) {
      work += control_work_cost(w[control_work(op, w[op + 2])])
    }
  }
  out.keys_lo = dyn_lo
  out.keys_hi = dyn_hi
  out.schema = schema
  out.work = work
}

///|
pub fn route_work(
  w : FixedArray[Int32],
  route : Int32,
  keys : ReadOnlyArray[@control.Control],
) -> Int32 {
  let schema = param_schema(keys)
  let f = follower()
  plan_follows(f, Local(w), route, keys, schema)
  f.work
}

///|
pub fn bind_follower(
  f : Follower,
  q : ScoreQuery,
  i : Int32,
  keys : ReadOnlyArray[@control.Control],
  schema~ : ParamSchema,
) -> Unit {
  let route = q.rows[i].route
  plan_follows(f, q.image, route, keys, schema)
  if (f.keys_lo | f.keys_hi) == 0UL {
    retire(f)
    return
  }
  f.image = q.image
  f.route = route
  f.placement = q.placement
  f.lap = q.lap
  f.entry = q.entry_tick
  f.ticks = q.ticks
}

///|
pub fn follows(f : Follower, key : @control.Control) -> Bool {
  if (f.keys_lo | f.keys_hi) == 0UL {
    return false
  }
  has_mask_bit(f.keys_lo, f.keys_hi, schema_follow_bit(f.schema, key))
}

///|
/// O(1) bit check against `f`'s active follow mask for an already-resolved
/// schema slot index.
pub fn has_follow_slot(f : Follower, slot : Int32) -> Bool {
  has_mask_bit(f.keys_lo, f.keys_hi, slot)
}

///|
/// Clear only the `K` active slots in `values` (`O(K)` via `ctz` bit-walk),
/// locate `clock` once into `bus.located`, and walk `f.route` once (`O(R + K)`),
/// populating `values[slot]` for every followed key present at this moment.
/// Returns `true` if `f` has any followed keys, `false` otherwise.
pub fn read_followed_controls(
  f : Follower,
  bus : BusReader,
  clock : @transport.Clock,
  values : FixedArray[@control.ControlValue],
) -> Bool {
  let lo = f.keys_lo
  let hi = f.keys_hi
  if (lo | hi) == 0UL {
    return false
  }
  let absent = @control.ControlValue::absent()
  let mut w_lo = lo
  while w_lo != 0UL {
    let bit = w_lo.ctz()
    values[bit] = absent
    w_lo = w_lo & (w_lo - 1UL)
  }
  let mut w_hi = hi
  while w_hi != 0UL {
    let bit = w_hi.ctz()
    values[64 + bit] = absent
    w_hi = w_hi & (w_hi - 1UL)
  }
  let t = bus.located
  f.locate(t, clock)
  walk_route(
    bus,
    f.image,
    -f.route,
    WalkFollow,
    t.c,
    t.num,
    t.den,
    f.entry,
    f.ticks,
    f.schema.instrument,
    f.schema,
    lo,
    hi,
    values,
  )
  true
}

///|
fn Follower::locate(
  f : Follower,
  t : Position,
  clock : @transport.Clock,
) -> Unit {
  t.from_tick(clock.tick(), f.ticks)
  if f.placement != 0 {
    subtract_origin(t, f.image, f.placement, f.lap)
    apply_section_rate(t, f.image, f.placement, to=SectionTime)
  }
}
