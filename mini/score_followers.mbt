///|
/// Same order as the Player's pool construction: sampler, then instruments.
const INSTRUMENT_BASE : Int32 = 1

///|
let pool_count : Int32 = INSTRUMENT_BASE + @sound.standard_instruments.length()

///|
/// The pool that plays the sound numbered `code` by `Sound::code`.
fn pool_of(code : Int32) -> Int32 {
  if code < 0 {
    0
  } else {
    INSTRUMENT_BASE + code
  }
}

///|
/// Bit zero of a selector means the underlying sound can pass through.
/// The remaining bits name the pools of possible overrides (up to 63 pools in UInt64).
fn Costing::follower_maxima(
  self : Costing,
  pools : ReadOnlyArray[@compiled.PoolProfile],
  places~ : @compiled.Places = @compiled.no_places,
  catalog~ : @sound.Catalog,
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
      @build.TAG_VOICE => 2UL << pool_of(w[p + 4])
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
      @build.TAG_NOTE | @build.TAG_CHORD => {
        let mask : UInt64 = if (voices & 1UL) == 0UL {
          voices >> 1
        } else {
          (voices >> 1) | (1UL << pool_of(w[p + 4]))
        }
        for pool in 0..<pool_count {
          if (mask & (1UL << pool)) != 0UL {
            let n = @build.route_place(w, route)
            if n >= 0 && pools[pool].has_body {
              let { effect, at, .. } = places.written[n]
              raise Mistake(
                at,
                "'\{catalog.effects()[effect].name}' cannot follow '\{pool_label(catalog, pool)}', whose notes all ring in one body",
              )
            }
            let cost = @build.route_work(w, route, pools[pool].keys)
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
