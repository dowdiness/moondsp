///|
/// One reusable binding per voice or pending onset. The clock is copied,
/// never borrowed from the current query or a reusable entry table.
struct Follower {
  mut image : FixedArray[Int32]
  mut route : Int32
  mut placement : Int32
  mut lap : Int64
  mut entry : Int64
  mut ticks : Int64
  followed : ControlSet
  mut schema : Schema
  mut work : Int32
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
    followed: ControlSet::empty(),
    schema: builtin_schema,
    work: 0,
  }
}

///|
pub fn retire(f : Follower) -> Unit {
  f.image = no_image
  f.followed.clear()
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
  target.followed.copy_from(source.followed)
  target.schema = source.schema
  target.work = source.work
  retire(source)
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
  let needs_outer_route = self.followed.reaches_beyond_sound()
  for route_link = -route; route_link != 0; route_link = image[route_link] {
    visits += 1
    let control_op = image[route_link + 1]
    if place_of(control_op) >= 0 {
      if !needs_outer_route {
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
    let slot = self.schema.slot_of_encoded(encoded_key)
    if !self.followed.contains(slot) {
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
  let limit = score_controls.length() + @control.MAX_FOLLOW_PARAMS
  out.followed.clear()
  for key in keys {
    if !key.follows() {
      continue
    }
    let slot = schema.follow_slot(key)
    guard slot >= 0 && slot < limit else {
      abort("follow key not in schema or exceeds follower mask")
    }
    out.followed.add(slot)
  }
  let cand_builtins = out.followed.builtins
  let cand_params_lo = out.followed.params_lo
  let cand_params_hi = out.followed.params_hi
  out.followed.clear()
  if (cand_builtins | cand_params_lo | cand_params_hi) == 0UL {
    out.schema = builtin_schema
    out.work = 0
    return
  }
  let mut passed_effect = false
  let needs_outer_route = mask_reaches_beyond_sound(
    cand_builtins, cand_params_lo, cand_params_hi,
  )
  for route_link = -route; route_link != 0; route_link = image[route_link] {
    let control_op = image[route_link + 1]
    if place_of(control_op) >= 0 {
      if !needs_outer_route {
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
    let slot = schema.slot_of_encoded(encoded_key)
    if !mask_contains(cand_builtins, cand_params_lo, cand_params_hi, slot) {
      continue
    }
    let is_dynamic = clock_has_branch_gate(image, image[route_link + 2]) ||
      op_has_provider(image, control_op)
    if is_dynamic {
      out.followed.add(slot)
    } else if @control.Control::nesting_encoded(encoded_key) is Override {
      out.followed.remove(slot)
    }
  }
  if out.followed.is_empty() {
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
  if f.followed.is_empty() {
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
  !f.followed.is_empty() && f.followed.contains(f.schema.follow_slot(key))
}

///|
fn Follower::locate(f : Follower, t : Position, tick : Int64) -> Unit {
  t.from_tick(tick, f.ticks)
  if f.placement != 0 {
    subtract_origin(t, f.image, f.placement, f.lap)
    apply_section_rate(t, f.image, f.placement, to=SectionTime)
  }
}
