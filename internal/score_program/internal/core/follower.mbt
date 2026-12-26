///|
/// One reusable binding per voice or pending onset. The clock is copied,
/// never borrowed from the current query or a reusable entry table.
struct Follower {
  mut image : Image
  mut route : Int32
  mut placement : Int32
  mut lap : Int64
  mut entry : Int64
  mut ticks : Int64
  mut keys : UInt64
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
    keys: 0UL,
    work: 0,
  }
}

///|
pub fn retire(f : Follower) -> Unit {
  f.image = no_image
  f.keys = 0UL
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
  target.keys = source.keys
  target.work = source.work
  retire(source)
}

///|
fn key_bit(key : @control.Control) -> UInt64 {
  match key {
    FollowParam(id, ..) => {
      guard id >= 0 && id < 41 else { abort("follow param index out of range") }
      1UL << (score_controls.length() + id)
    }
    OnsetParam(_, ..) => 0UL
    _ => 1UL << key.encode()
  }
}

///|
/// A scalar inside every still switches at the branch boundary. Ordinary
/// rate changes and mirrors alone cannot make a scalar vary.
fn key_work(w : Image, route : Int32, key : @control.Control) -> Int32 {
  let mut dynamic = false
  let mut work = 0
  for p = -route; p != 0; p = w[p] {
    work += 1
    let op = w[p + 1]
    if !sets_key(w, op, key) {
      continue
    }
    let mut gated = false
    for link = w[p + 2]; link != 0; link = w[link] {
      work += 1
      if w[w[link + 1].abs()] == 20 {
        gated = true
      }
    }
    let has_provider = w[op] == TAG_CONTROL && control_has_provider(w[op + 1])
    if has_provider {
      work += control_work_cost(w[control_work(op, w[op + 2])])
    }
    if gated || has_provider {
      dynamic = true
    } else if key.nesting() is Override {
      dynamic = false
    }
  }
  if dynamic {
    work
  } else {
    0
  }
}

///|
pub fn follower_work(f : Follower) -> Int32 {
  f.work
}

///|
fn plan_follows(
  out : Follower,
  w : Image,
  route : Int32,
  keys : ReadOnlyArray[@control.Control],
) -> Unit {
  let mut mask = 0UL
  let mut work = 0
  for i in 0..<keys.length() {
    let key = keys[i]
    if !key.follows() || (mask & key_bit(key)) != 0UL {
      continue
    }
    let cost = key_work(w, route, key)
    if cost > 0 {
      mask = mask | key_bit(key)
      work += cost
    }
  }
  out.keys = mask
  out.work = work
}

///|
pub fn route_work(
  w : FixedArray[Int32],
  route : Int32,
  keys : ReadOnlyArray[@control.Control],
) -> Int32 {
  let mut mask = 0UL
  let mut work = 0
  for i in 0..<keys.length() {
    let key = keys[i]
    if !key.follows() || (mask & key_bit(key)) != 0UL {
      continue
    }
    let cost = key_work(Local(w), route, key)
    if cost > 0 {
      mask = mask | key_bit(key)
      work += cost
    }
  }
  work
}

///|
pub fn bind_follower(
  f : Follower,
  q : ScoreQuery,
  i : Int32,
  keys : ReadOnlyArray[@control.Control],
) -> Unit {
  let route = q.rows[i].route
  plan_follows(f, q.image, route, keys)
  if f.keys == 0UL {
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
  (f.keys & key_bit(key)) != 0UL
}

///|
pub fn sample(
  f : Follower,
  bus : BusReader,
  key : @control.Control,
  clock : @transport.Clock,
) -> @control.ControlValue {
  guard follows(f, key) else { abort("key has no follower") }
  let t = bus.time
  f.locate(t, clock)
  image_read_mixed(
    bus,
    f.image,
    f.route,
    key,
    t.c,
    t.num,
    t.den,
    f.entry,
    f.ticks,
  )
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
