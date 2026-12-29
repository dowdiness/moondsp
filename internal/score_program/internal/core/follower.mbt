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
fn has_earlier_key(
  keys : ReadOnlyArray[@control.Control],
  limit : Int32,
  key : @control.Control,
) -> Bool {
  for i in 0..<limit {
    if keys[i] == key {
      return true
    }
  }
  false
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
    if ends_at(op, key) {
      break
    }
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
  schema : ParamSchema,
) -> Unit {
  let mut seen_lo = 0UL
  let mut seen_hi = 0UL
  let mut lo = 0UL
  let mut hi = 0UL
  let mut work = 0
  for i in 0..<keys.length() {
    let key = keys[i]
    if !key.follows() {
      continue
    }
    let bit = schema_follow_bit(schema, key)
    guard bit >= 0 && bit < FOLLOWER_MASK_BITS else {
      abort("follow key not in schema or exceeds 128-bit follower mask")
    }
    if has_mask_bit(seen_lo, seen_hi, bit) {
      continue
    }
    if bit < 64 {
      seen_lo = seen_lo | (1UL << bit)
    } else {
      seen_hi = seen_hi | (1UL << (bit - 64))
    }
    let cost = key_work(w, route, key)
    if cost > 0 {
      if bit < 64 {
        lo = lo | (1UL << bit)
      } else {
        hi = hi | (1UL << (bit - 64))
      }
      work += cost
    }
  }
  out.keys_lo = lo
  out.keys_hi = hi
  out.schema = if (lo | hi) == 0UL { empty_schema } else { schema }
  out.work = work
}

///|
pub fn route_work(
  w : FixedArray[Int32],
  route : Int32,
  keys : ReadOnlyArray[@control.Control],
) -> Int32 {
  let mut follow_params = 0
  let mut work = 0
  for i in 0..<keys.length() {
    let key = keys[i]
    if !key.follows() || has_earlier_key(keys, i, key) {
      continue
    }
    if key.is_instrument_param() {
      follow_params += 1
      guard follow_params <= max_follow_slots else {
        abort("follow key exceeds 128-bit follower mask")
      }
    }
    work += key_work(Local(w), route, key)
  }
  work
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
fn sample_unchecked(
  f : Follower,
  bus : BusReader,
  key : @control.Control,
  clock : @transport.Clock,
) -> @control.ControlValue {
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
pub fn sample_if_followed(
  f : Follower,
  bus : BusReader,
  key : @control.Control,
  clock : @transport.Clock,
) -> @control.ControlValue {
  if !follows(f, key) {
    return @control.ControlValue::absent()
  }
  sample_unchecked(f, bus, key, clock)
}

///|
pub fn sample(
  f : Follower,
  bus : BusReader,
  key : @control.Control,
  clock : @transport.Clock,
) -> @control.ControlValue {
  guard follows(f, key) else { abort("key has no follower") }
  sample_unchecked(f, bus, key, clock)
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
