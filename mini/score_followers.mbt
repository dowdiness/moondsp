///|
/// Same order as the Player's pool construction: sampler, drums, instruments.
let instrument_base : Int32 = 1 + score_drums.length()

///|
let pool_count : Int32 = instrument_base + @sound.Instrument::all().length()

///|
/// Bit zero of a selector means the underlying sound can pass through.
/// The remaining bits name the pools of possible overrides (up to 63 pools in UInt64).
fn Costing::follower_maxima(
  self : Costing,
  pools : ReadOnlyArray[@compiled.PoolProfile],
) -> FixedArray[Int32] raise SourceProblem {
  let w = self.words
  let pool_count = pools.length()
  guard pool_count <= 63 else {
    abort("pool count exceeds UInt64 selector bitmask")
  }
  let peaks = FixedArray::make(pool_count, 0)
  let selectors : Map[Int32, UInt64] = Map([])
  fn selector(p : Int32) -> UInt64 raise SourceProblem {
    self.charge(1)
    if selectors.get(p) is Some(mask) {
      return mask
    }
    let mask : UInt64 = match w[p] {
      0 => 1UL
      5 => 2UL << (instrument_base + w[p + 4])
      6 => 2UL
      _ => {
        let mut union : UInt64 = if w[p] == 18 || w[p] == 19 {
          1UL
        } else {
          0UL
        }
        for i in 0..<w[p + 1] {
          union = union | selector(w[p + 4 + i])
        }
        union
      }
    }
    selectors[p] = mask
    mask
  }
  let seen : Map[(Int32, Int32, UInt64), Unit] = Map([])
  let fallback = instrument_base + @sound.Instrument::default().number()
  fn visit(
    p : Int32,
    route : Int32,
    voices : UInt64,
  ) -> Unit raise SourceProblem {
    if route == 0 {
      return
    }
    self.charge(1)
    let state = (p, route, voices)
    if seen.contains(state) {
      return
    }
    seen[state] = ()
    match w[p] {
      0 => ()
      1 | 2 | 3 | 4 => {
        let base = match w[p] {
          1 => 1 + w[p + 4]
          2 => 0
          _ => fallback
        }
        let mask : UInt64 = if w[p] == 1 {
          1UL << base
        } else if (voices & 1UL) == 0UL {
          voices >> 1
        } else {
          (voices >> 1) | (1UL << base)
        }
        for pool in 0..<pool_count {
          if (mask & (1UL << pool)) != 0UL {
            let cost = @build.route_work(w, route, pools[pool].keys[:])
            peaks[pool] = peaks[pool].max(cost)
          }
        }
      }
      12 | 20 | 21 =>
        for i in 0..<w[p + 1] {
          visit(w[p + 4 + i], @build.branch_route(w, route, i), voices)
        }
      22 => {
        let next = if (voices & 1UL) == 0UL {
          voices
        } else {
          (voices - 1UL) | selector(w[p + 5])
        }
        visit(w[p + 4], route, next)
      }
      23 | 24 | 25 => visit(w[p + 4], route, voices)
      _ =>
        for i in 0..<w[p + 1] {
          visit(w[p + 4 + i], route, voices)
        }
    }
  }
  let image = ScoreImage(w)
  for part_index in 0..<image.part_count() {
    let material = image.material_for_part(part_index)
    if material.member_count(image) != 0 {
      visit(material.root_node(image), @build.route_root(w, material.0), 1UL)
    }
  }
  peaks
}
