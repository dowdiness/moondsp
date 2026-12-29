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
fn has_non_sound_bit(lo : UInt64, hi : UInt64) -> Bool {
  (lo & sound_control_mask.lnot()) != 0UL || hi != 0UL
}

///|
fn Follower::clear_mask(self : Follower) -> Unit {
  self.keys_lo = 0UL
  self.keys_hi = 0UL
}

///|
fn Follower::has_any_follows(self : Follower) -> Bool {
  (self.keys_lo | self.keys_hi) != 0UL
}

///|
fn Follower::add_mask_bit(self : Follower, bit : Int32) -> Unit {
  if bit < 64 {
    self.keys_lo = self.keys_lo | (1UL << bit)
  } else {
    self.keys_hi = self.keys_hi | (1UL << (bit - 64))
  }
}

///|
fn Follower::remove_mask_bit(self : Follower, bit : Int32) -> Unit {
  if bit < 64 {
    self.keys_lo = self.keys_lo & (1UL << bit).lnot()
  } else {
    self.keys_hi = self.keys_hi & (1UL << (bit - 64))
  }
}

///|
pub fn follower_work(f : Follower) -> Int32 {
  f.work
}

///|
/// Whether any link on `clock_link` is an `.every` branch gate (tag 20), which
/// can make even a scalar control vary across cycles.
fn clock_has_branch_gate(image : Image, clock_link : Int32) -> Bool {
  for link = clock_link; link != 0; link = image[link] {
    if image[image[link + 1].abs()] == 20 {
      return true
    }
  }
  false
}

///|
/// Number of clock links traversed by `map_clock` for `clock_link`.
fn clock_visit_cost(image : Image, clock_link : Int32) -> Int32 {
  let mut visits = 0
  for link = clock_link; link != 0; link = image[link] {
    visits += 1
  }
  visits
}

///|
fn op_has_provider(image : Image, op : Int32) -> Bool {
  image[op] == TAG_CONTROL && control_has_provider(image[op + 1])
}

///|
fn op_provider_cost(image : Image, op : Int32) -> Int32 {
  if op_has_provider(image, op) {
    control_work_cost(image[control_work(op, image[op + 2])])
  } else {
    0
  }
}

///|
/// Whether an encoded control combines multiplicatively (so a static outer
/// value scales an inner dynamic signal rather than shadowing it).
fn is_multiplicative_control(encoded_key : Int32) -> Bool {
  encoded_key == @control.Control::Gain.encode() ||
  encoded_key == @control.Control::GateRatio.encode()
}

///|
/// Compute the exact worst-case `WalkMode::Follow` visit count for the active
/// follow mask currently stored in `self`.
fn Follower::count_follow_visits(
  self : Follower,
  image : Image,
  route : Int32,
) -> Int32 {
  let mut visits = 0
  let mut passed_effect = false
  let follows_non_sound = has_non_sound_bit(self.keys_lo, self.keys_hi)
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
    if !has_mask_bit(self.keys_lo, self.keys_hi, bit) {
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
  image : Image,
  route : Int32,
  keys : ReadOnlyArray[@control.Control],
  schema : ParamSchema,
) -> Unit {
  let mut candidate_lo = 0UL
  let mut candidate_hi = 0UL
  for i in 0..<keys.length() {
    let key = keys[i]
    if !key.follows() {
      continue
    }
    let bit = schema.follow_bit(key)
    guard bit >= 0 && bit < FOLLOWER_MASK_BITS else {
      abort("follow key not in schema or exceeds 128-bit follower mask")
    }
    if bit < 64 {
      candidate_lo = candidate_lo | (1UL << bit)
    } else {
      candidate_hi = candidate_hi | (1UL << (bit - 64))
    }
  }
  out.clear_mask()
  if (candidate_lo | candidate_hi) == 0UL {
    out.schema = builtin_schema
    out.work = 0
    return
  }
  // Scan inside-out to find which candidate keys are dynamic on this route.
  // A scalar inside `.every` still switches at the branch boundary; ordinary
  // rate changes and mirrors alone cannot make a scalar vary.
  let mut passed_effect = false
  let candidate_has_non_sound = has_non_sound_bit(candidate_lo, candidate_hi)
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
    if !has_mask_bit(candidate_lo, candidate_hi, bit) {
      continue
    }
    let is_dynamic = clock_has_branch_gate(image, image[route_link + 2]) ||
      op_has_provider(image, control_op)
    if is_dynamic {
      out.add_mask_bit(bit)
    } else if !is_multiplicative_control(encoded_key) {
      out.remove_mask_bit(bit)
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
  let schema = ParamSchema(keys)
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
  schema~ : ParamSchema = builtin_schema,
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
  has_mask_bit(f.keys_lo, f.keys_hi, f.schema.follow_bit(key))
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
