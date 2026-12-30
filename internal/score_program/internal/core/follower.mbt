///|
/// One reusable binding per voice or pending onset. The clock is copied,
/// never borrowed from the current query or a reusable entry table.
///
/// Inline `UInt64` mask words avoid WasmGC `#valtype` struct boxing:
/// - `keys_bi` bits `0 ..< 64`: built-in controls (`Control::encode()`)
/// - `keys_lo` / `keys_hi`: 128 dense `FollowParam` slots (`0 ..< 64`, `64 ..< 128`)
struct Follower {
  mut image : FixedArray[Int32]
  mut route : Int32
  mut placement : Int32
  mut lap : Int64
  mut entry : Int64
  mut ticks : Int64
  mut keys_bi : UInt64
  mut keys_lo : UInt64
  mut keys_hi : UInt64
  mut schema : Schema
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
    keys_bi: 0UL,
    keys_lo: 0UL,
    keys_hi: 0UL,
    schema: builtin_schema,
    work: 0,
  }
}

///|
pub fn retire(f : Follower) -> Unit {
  f.image = no_image
  f.clear_mask()
  f.schema = builtin_schema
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
  target.keys_bi = source.keys_bi
  target.keys_lo = source.keys_lo
  target.keys_hi = source.keys_hi
  target.schema = source.schema
  target.work = source.work
  retire(source)
}

///|
fn has_mask_bit(bi : UInt64, lo : UInt64, hi : UInt64, slot : Int32) -> Bool {
  let base = score_controls.length()
  if slot < 0 || slot >= base + MAX_FOLLOW_SLOTS {
    false
  } else if slot < base {
    (bi & (1UL << slot)) != 0UL
  } else {
    let f = slot - base
    ((if f < 64 { lo } else { hi }) & (1UL << (f & 63))) != 0UL
  }
}

///|
fn has_non_sound_bit(bi : UInt64, lo : UInt64, hi : UInt64) -> Bool {
  (bi & sound_control_mask.lnot()) != 0UL || (lo | hi) != 0UL
}

///|
fn Follower::clear_mask(self : Follower) -> Unit {
  self.keys_bi = 0UL
  self.keys_lo = 0UL
  self.keys_hi = 0UL
}

///|
fn Follower::has_any_follows(self : Follower) -> Bool {
  (self.keys_bi | self.keys_lo | self.keys_hi) != 0UL
}

///|
fn with_bit(word : UInt64, bit : Int32, on : Bool) -> UInt64 {
  let flag = 1UL << (bit & 63)
  if on {
    word | flag
  } else {
    word & flag.lnot()
  }
}

///|
fn Follower::set_mask_bit(self : Follower, slot : Int32, on : Bool) -> Unit {
  let base = score_controls.length()
  if slot < base {
    self.keys_bi = with_bit(self.keys_bi, slot, on)
  } else if slot - base < 64 {
    self.keys_lo = with_bit(self.keys_lo, slot - base, on)
  } else {
    self.keys_hi = with_bit(self.keys_hi, slot - base, on)
  }
}

///|
pub fn follower_work(f : Follower) -> Int32 {
  f.work
}

///|
/// Whether any link on `clock_link` is an `.every` branch gate (tag 20), which
/// can make even a scalar control vary across cycles.
fn clock_has_branch_gate(image : FixedArray[Int32], clock_link : Int32) -> Bool {
  for link = clock_link; link != 0; link = image[link] {
    if image[image[link + 1].abs()] == 20 {
      return true
    }
  }
  false
}

///|
/// Number of clock links traversed by `map_clock` for `clock_link`.
fn clock_visit_cost(image : FixedArray[Int32], clock_link : Int32) -> Int32 {
  let mut visits = 0
  for link = clock_link; link != 0; link = image[link] {
    visits += 1
  }
  visits
}

///|
fn op_has_provider(image : FixedArray[Int32], op : Int32) -> Bool {
  image[op] == TAG_CONTROL && control_has_provider(image[op + 1])
}

///|
fn op_provider_cost(image : FixedArray[Int32], op : Int32) -> Int32 {
  if op_has_provider(image, op) {
    control_work_cost(image[control_work(op, image[op + 2])])
  } else {
    0
  }
}

///|
/// Compute the exact worst-case `WalkMode::Follow` visit count for the active
/// follow mask currently stored in `self`.
fn Follower::count_follow_visits(
  self : Follower,
  image : FixedArray[Int32],
  route : Int32,
) -> Int32 {
  let mut visits = 0
  let mut passed_effect = false
  let follows_non_sound = has_non_sound_bit(
    self.keys_bi,
    self.keys_lo,
    self.keys_hi,
  )
  for route_link = -route; route_link != 0; route_link = image[route_link] {
    visits += 1
    let control_op = image[route_link + 1]
    if place_of(control_op) >= 0 {
      if !follows_non_sound {
        break
      }
      passed_effect = true
      continue
    }
    let encoded_key = op_key_for_instrument(
      image,
      control_op,
      self.schema.instrument,
    )
    if encoded_key < 0 ||
      (passed_effect && @control.Control::is_encoded_about_sound(encoded_key)) {
      continue
    }
    let bit = self.schema.slot_of_encoded(encoded_key)
    if !has_mask_bit(self.keys_bi, self.keys_lo, self.keys_hi, bit) {
      continue
    }
    visits += clock_visit_cost(image, image[route_link + 2]) +
      op_provider_cost(image, control_op)
  }
  visits
}

///|
/// Single-pass follow planner: identifies all dynamic keys in `keys` on `route`
/// (excluding keys shadowed by a static outer `Override`) and computes the exact
/// worst-case `Follow` visit count (`O(R + K)`).
fn plan_follows(
  out : Follower,
  image : FixedArray[Int32],
  route : Int32,
  keys : ReadOnlyArray[@control.Control],
  schema : Schema,
) -> Unit {
  let limit = score_controls.length() + MAX_FOLLOW_SLOTS
  out.clear_mask()
  for key in keys {
    if !key.follows() {
      continue
    }
    let slot = schema.follow_bit(key)
    guard slot >= 0 && slot < limit else {
      abort("follow key not in schema or exceeds follower mask")
    }
    out.set_mask_bit(slot, true)
  }
  let (cand_bi, cand_lo, cand_hi) = (out.keys_bi, out.keys_lo, out.keys_hi)
  out.clear_mask()
  if (cand_bi | cand_lo | cand_hi) == 0UL {
    out.schema = builtin_schema
    out.work = 0
    return
  }
  let mut passed_effect = false
  let candidate_has_non_sound = has_non_sound_bit(cand_bi, cand_lo, cand_hi)
  for route_link = -route; route_link != 0; route_link = image[route_link] {
    let control_op = image[route_link + 1]
    if place_of(control_op) >= 0 {
      if !candidate_has_non_sound {
        break
      }
      passed_effect = true
      continue
    }
    let encoded_key = op_key_for_instrument(
      image,
      control_op,
      schema.instrument,
    )
    if encoded_key < 0 ||
      (passed_effect && @control.Control::is_encoded_about_sound(encoded_key)) {
      continue
    }
    let bit = schema.slot_of_encoded(encoded_key)
    if !has_mask_bit(cand_bi, cand_lo, cand_hi, bit) {
      continue
    }
    let is_dynamic = clock_has_branch_gate(image, image[route_link + 2]) ||
      op_has_provider(image, control_op)
    if is_dynamic {
      out.set_mask_bit(bit, true)
    } else if @control.Control::nesting_encoded(encoded_key) is Override {
      out.set_mask_bit(bit, false)
    }
  }
  if !out.has_any_follows() {
    out.schema = builtin_schema
    out.work = 0
    return
  }
  out.schema = schema
  out.work = out.count_follow_visits(image, route)
}

///|
pub fn route_work(
  w : FixedArray[Int32],
  route : Int32,
  keys : ReadOnlyArray[@control.Control],
) -> Int32 {
  let schema = Schema(keys)
  let f = follower()
  plan_follows(f, w, route, keys, schema)
  f.work
}

///|
pub fn bind_follower(
  f : Follower,
  q : ScoreQuery,
  i : Int32,
  keys : ReadOnlyArray[@control.Control],
  schema~ : Schema = builtin_schema,
) -> Unit {
  let route = q.rows[i].route
  plan_follows(f, q.image, route, keys, schema)
  if !f.has_any_follows() {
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
  if !f.has_any_follows() {
    return false
  }
  has_mask_bit(f.keys_bi, f.keys_lo, f.keys_hi, f.schema.follow_bit(key))
}

///|
fn Follower::locate(f : Follower, t : Position, tick : Int64) -> Unit {
  t.from_tick(tick, f.ticks)
  if f.placement != 0 {
    subtract_origin(t, f.image, f.placement, f.lap)
    apply_section_rate(t, f.image, f.placement, to=SectionTime)
  }
}
