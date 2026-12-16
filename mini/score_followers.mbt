///|
/// Same order as the Player's pool construction: sampler, drums, instruments.
let instrument_base : Int32 = 1 + score_drums.length()

///|
let pool_count : Int32 = instrument_base + score_instruments.length()

///|
/// Bit zero of a selector means the underlying sound can pass through.
/// The remaining bits name the pools of possible overrides.
fn Costing::follower_maxima(
  self : Costing,
  keys : FixedArray[FixedArray[@control.Control]],
) -> FixedArray[Int32] raise SourceProblem {
  let w = self.words
  let peaks = FixedArray::make(pool_count, 0)
  let selectors : Map[Int32, Int32] = Map([])
  fn selector(p : Int32) -> Int32 raise SourceProblem {
    self.charge(1)
    if selectors.get(p) is Some(mask) {
      return mask
    }
    let mask = match w[p] {
      0 => 1
      5 => 2 << (instrument_base + w[p + 4])
      6 => 2
      _ => {
        let mut union = if w[p] == 18 || w[p] == 19 { 1 } else { 0 }
        for i in 0..<w[p + 1] {
          union = union | selector(w[p + 4 + i])
        }
        union
      }
    }
    selectors[p] = mask
    mask
  }
  let seen : Map[(Int32, Int32, Int32), Unit] = Map([])
  let fallback = instrument_base +
    score_instruments.search(@sound.Instrument::default()).unwrap()
  fn visit(
    p : Int32,
    route : Int32,
    voices : Int32,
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
        let mask = if w[p] == 1 {
          1 << base
        } else if (voices & 1) == 0 {
          voices >> 1
        } else {
          (voices >> 1) | (1 << base)
        }
        for pool in 0..<pool_count {
          if (mask & (1 << pool)) != 0 {
            let cost = @build.route_work(w, route, keys[pool])
            peaks[pool] = peaks[pool].max(cost)
          }
        }
      }
      12 | 20 | 21 =>
        for i in 0..<w[p + 1] {
          visit(w[p + 4 + i], @build.branch_route(w, route, i), voices)
        }
      22 => {
        let next = if (voices & 1) == 0 {
          voices
        } else {
          (voices - 1) | selector(w[p + 5])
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
  let count = if w[14] == 0 { 1 } else { w[w[15] + 4] }
  for i in 0..<count {
    let m = if w[14] == 0 { w[15] } else { w[w[song_row(w, i) + 1]] }
    if w[m + 1] != 0 {
      visit(w[m], @build.route_root(w, m), 1)
    }
  }
  peaks
}
