///|
/// One reusable binding per voice or pending onset. The clock is copied,
/// never borrowed from the current query or a reusable entry table.
///
/// Inline `UInt64` mask words avoid WasmGC `#valtype` struct boxing and keep
/// built-in control capacity independent of user `FollowParam` capacity:
/// - `builtin_keys` bits `0 ..< 64`: built-in controls (`Control::encode()`)
/// - `follow_lo` bits `0 ..< 64`: dense `FollowParam` indices `0 ..< 64` (mask bits `64 ..< 128`)
/// - `follow_hi` bits `0 ..< 64`: dense `FollowParam` indices `64 ..< 128` (mask bits `128 ..< 192`)
struct Follower {
  mut image : FixedArray[Int32]
  mut route : Int32
  mut placement : Int32
  mut lap : Int64
  mut entry : Int64
  mut ticks : Int64
  mut builtin_keys : UInt64
  mut follow_lo : UInt64
  mut follow_hi : UInt64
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
    builtin_keys: 0UL,
    follow_lo: 0UL,
    follow_hi: 0UL,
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
  target.builtin_keys = source.builtin_keys
  target.follow_lo = source.follow_lo
  target.follow_hi = source.follow_hi
  target.schema = source.schema
  target.work = source.work
  retire(source)
}

///|
fn has_mask_bit(
  builtin_keys : UInt64,
  follow_lo : UInt64,
  follow_hi : UInt64,
  bit : Int32,
) -> Bool {
  if bit < 0 || bit >= FOLLOWER_MASK_BITS {
    false
  } else if bit < 64 {
    (builtin_keys & (1UL << bit)) != 0UL
  } else if bit < 128 {
    (follow_lo & (1UL << (bit - 64))) != 0UL
  } else {
    (follow_hi & (1UL << (bit - 128))) != 0UL
  }
}

///|
fn has_non_sound_bit(
  builtin_keys : UInt64,
  follow_lo : UInt64,
  follow_hi : UInt64,
) -> Bool {
  (builtin_keys & sound_control_mask.lnot()) != 0UL ||
  (follow_lo | follow_hi) != 0UL
}

///|
fn Follower::clear_mask(self : Follower) -> Unit {
  self.builtin_keys = 0UL
  self.follow_lo = 0UL
  self.follow_hi = 0UL
}

///|
fn Follower::has_any_follows(self : Follower) -> Bool {
  (self.builtin_keys | self.follow_lo | self.follow_hi) != 0UL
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
    self.builtin_keys,
    self.follow_lo,
    self.follow_hi,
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
    let bit = self.schema.bit_of_slot(self.schema.slot_of_encoded(encoded_key))
    if !has_mask_bit(self.builtin_keys, self.follow_lo, self.follow_hi, bit) {
      continue
    }
    visits += clock_visit_cost(image, image[route_link + 2]) +
      op_provider_cost(image, control_op)
  }
  visits
}

///|
/// Single-pass follow planner: identifies all dynamic keys in `keys` on `route`
/// (excluding keys shadowed by a static outer `Override`) in local `UInt64`
/// registers, stores the immutable result into `out`, and computes the exact
/// worst-case `Follow` visit count (`O(R + K)`).
fn plan_follows(
  out : Follower,
  image : FixedArray[Int32],
  route : Int32,
  keys : ReadOnlyArray[@control.Control],
  schema : Schema,
) -> Unit {
  let mut candidate_builtin = 0UL
  let mut candidate_follow_lo = 0UL
  let mut candidate_follow_hi = 0UL
  for i in 0..<keys.length() {
    let key = keys[i]
    if !key.follows() {
      continue
    }
    let bit = schema.follow_bit(key)
    guard bit >= 0 && bit < FOLLOWER_MASK_BITS else {
      abort("follow key not in schema or exceeds follower mask")
    }
    if bit < 64 {
      candidate_builtin = candidate_builtin | (1UL << bit)
    } else if bit < 128 {
      candidate_follow_lo = candidate_follow_lo | (1UL << (bit - 64))
    } else {
      candidate_follow_hi = candidate_follow_hi | (1UL << (bit - 128))
    }
  }
  if (candidate_builtin | candidate_follow_lo | candidate_follow_hi) == 0UL {
    out.clear_mask()
    out.schema = builtin_schema
    out.work = 0
    return
  }
  // Scan inside-out to find which candidate keys are dynamic on this route.
  // A scalar inside `.every` still switches at the branch boundary; ordinary
  // rate changes and mirrors alone cannot make a scalar vary.
  let mut active_builtin = 0UL
  let mut active_follow_lo = 0UL
  let mut active_follow_hi = 0UL
  let mut passed_effect = false
  let candidate_has_non_sound = has_non_sound_bit(
    candidate_builtin, candidate_follow_lo, candidate_follow_hi,
  )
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
    let bit = schema.bit_of_slot(schema.slot_of_encoded(encoded_key))
    if !has_mask_bit(
        candidate_builtin, candidate_follow_lo, candidate_follow_hi, bit,
      ) {
      continue
    }
    let is_dynamic = clock_has_branch_gate(image, image[route_link + 2]) ||
      op_has_provider(image, control_op)
    if is_dynamic {
      if bit < 64 {
        active_builtin = active_builtin | (1UL << bit)
      } else if bit < 128 {
        active_follow_lo = active_follow_lo | (1UL << (bit - 64))
      } else {
        active_follow_hi = active_follow_hi | (1UL << (bit - 128))
      }
    } else if @control.Control::nesting_encoded(encoded_key) is Override {
      if bit < 64 {
        active_builtin = active_builtin & (1UL << bit).lnot()
      } else if bit < 128 {
        active_follow_lo = active_follow_lo & (1UL << (bit - 64)).lnot()
      } else {
        active_follow_hi = active_follow_hi & (1UL << (bit - 128)).lnot()
      }
    }
  }
  if (active_builtin | active_follow_lo | active_follow_hi) == 0UL {
    out.clear_mask()
    out.schema = builtin_schema
    out.work = 0
    return
  }
  out.builtin_keys = active_builtin
  out.follow_lo = active_follow_lo
  out.follow_hi = active_follow_hi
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
  has_mask_bit(
    f.builtin_keys,
    f.follow_lo,
    f.follow_hi,
    f.schema.follow_bit(key),
  )
}

///|
fn Follower::locate(f : Follower, t : Position, tick : Int64) -> Unit {
  t.from_tick(tick, f.ticks)
  if f.placement != 0 {
    subtract_origin(t, f.image, f.placement, f.lap)
    apply_section_rate(t, f.image, f.placement, to=SectionTime)
  }
}
