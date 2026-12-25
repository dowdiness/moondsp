///|
pub const SLOTS = 131

///|
pub const HEADER_WORDS = 512

///|
pub const BASE = 1

///|
pub const REQUEST = 2

///|
pub const RESTART = 3

///|
pub const SIZE = 4

///|
pub const PREFIX = 5

///|
pub const COUNT = 6

///|
pub const RUN = 7

///|
pub const ACK = 8

///|
pub const DECISION = 9

///|
pub const RATE = 10

///|
pub const FRAMES = 11

///|
pub const POOLS = 12

///|
pub const ROWS = 16

///|
pub const MASKS : Int32 = ROWS + MEMBER_LIMIT

///|
pub fn header_fits_pools(pools : Int32) -> Bool {
  pools >= 1 && pools <= (HEADER_WORDS - MASKS) / 2
}

///|
pub fn pool_voices_slot(pools : Int32, pool : Int32) -> Int32 {
  MASKS + pools + pool
}

///|
struct Arena {
  slots : FixedArray[Program]
  read : Region
  mut base : Int32
  mut grant : Int32
  live : FixedArray[Bool]
}

///|
pub fn arena(read : Region) -> Arena {
  let slots = FixedArray::makei(SLOTS, i => {
    slot(HEADER_WORDS + i * SLOT_WORDS, read)
  })
  { slots, read, base: 0, grant: 1, live: FixedArray::make(SLOTS, false), }
}

///|
pub fn selection(a : Arena) -> Program {
  a.slots[a.base - 1]
}

///|
pub fn arena_base(a : Arena) -> Int32 {
  a.base
}

///|
pub fn setting(a : Arena, index : Int32) -> Double {
  image_score_i64(selection(a).image, index * 2).reinterpret_as_double()
}

///|
/// The first restart has no base or predecessors. Only the reader exists;
/// there is no shared memory or concurrent writer during warmup.
#cfg(target="wasm-gc")
pub fn warmup_region() -> Region {
  let (words, prefix) = warmup_note()
  i => {
    match i {
      1 | 6 => 0
      4 => words.length()
      5 => prefix
      _ => words[i - HEADER_WORDS]
    }
  }
}

///|
/// The caller acquired the negative grant. Only the transaction area and
/// that grant's descriptor may be read before the decision.
pub fn incoming(a : Arena, published : Int32) -> Program {
  let read_word = a.read
  guard published == a.grant && region_get(read_word, BASE) == a.base else {
    abort("invalid publication")
  }
  let size = region_get(read_word, SIZE)
  let prefix = region_get(read_word, PREFIX)
  let count = region_get(read_word, COUNT)
  guard size <= SLOT_WORDS &&
    prefix >= 18 &&
    prefix <= size - 13 &&
    count >= -1 &&
    count <= MEMBER_LIMIT else {
    abort("invalid transaction")
  }
  let p = a.slots[published - 1]
  bind_slot(p, size, prefix)
  p
}

///|
pub fn stage_entries(a : Arena, run : Performance) -> Bool {
  let count = region_get(a.read, COUNT)
  if count == -1 {
    return false
  }
  let p = a.slots[a.grant - 1]
  guard run.program is Some(base) &&
    physical_equal(base, selection(a)) &&
    p.looped == base.looped else {
    abort("wrong comparison base")
  }
  if p.looped {
    guard count == p.image[p.table + 1] else { abort("incomplete comparison") }
    for i in 0..<count {
      let code = region_get(a.read, ROWS + i)
      guard code >= 0 && code <= base.image[base.table + 1] else {
        abort("invalid predecessor")
      }
      run.inactive[i] = if code == 0 {
        run.clock.tick()
      } else {
        run.active[code - 1]
      }
    }
  } else if count != 0 {
    abort("unexpected song predecessors")
  }
  true
}

///|
pub fn select_grant(a : Arena) -> Unit {
  a.base = a.grant
}

///|
pub fn continue_selected(a : Arena, run : Performance) -> Unit {
  let previous = run.active
  run.active = run.inactive
  run.inactive = previous
  install(run, selection(a))
}

///|
/// Mark once per reader, not once per (slot, reader) pair. A retired
/// follower has the empty local image and retains no arena storage.
pub fn begin_census(a : Arena) -> Unit {
  a.live.fill(false)
  if a.base != 0 {
    a.live[a.base - 1] = true
  }
}

///|
pub fn mark_reader(a : Arena, f : Follower) -> Unit {
  if slot_read_by(f) is Some(index) {
    a.live[index] = true
  }
}

///|
fn slot_read_by(f : Follower) -> Int32? {
  match f.image {
    Shared(offset, _) => Some((offset - HEADER_WORDS) / SLOT_WORDS)
    _ => None
  }
}

///|
/// The slot for the next score, in turn, so the one written longest ago comes
/// first. When every slot still has a reader it is the next one but the base,
/// and `release_grant` has to take its readers from it.
pub fn next_grant(a : Arena) -> Int32 {
  let index = for n in 0..<SLOTS {
    let index = (a.grant + n) % SLOTS
    if !a.live[index] {
      break index
    }
  } nobreak {
    let next = a.grant % SLOTS
    if next + 1 == a.base {
      a.base % SLOTS
    } else {
      next
    }
  }
  a.grant = index + 1
  a.grant
}

///|
/// Let go of the granted slot before the next score is written there.
pub fn release_grant(a : Arena, f : Follower) -> Unit {
  if slot_read_by(f) is Some(index) && index + 1 == a.grant {
    retire(f)
  }
}
