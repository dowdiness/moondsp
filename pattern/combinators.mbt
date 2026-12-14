///|
pub fn[A] sequence(pats : Array[Pat[A]]) -> Pat[A] {
  let n = pats.length()
  if n == 0 {
    return Pat::silence()
  }
  let pats = pats.copy()
  let map = TimeMap::sequence(n)
  make_pat(
    (arc, out) => map.query_into(pats, arc, out),
    map.period(periods_lcm(pats.iter().map(pat => pat.metadata.period))),
    Opaque([]),
    Anonymous,
    combine_signature("sequence", pats),
    repeat_period=map.period(
      periods_lcm(pats.iter().map(pat => pat.metadata.repeat_period)),
    ),
  )
}

///|
/// Sequence patterns whose weights determine their cycle shares.
/// In cycle c each child plays its own cycle c over its entire slot.
pub fn[A] sequence_weighted(slots : WeightedSlots[Pat[A]]) -> Pat[A] {
  sequence_weighted_known(slots.members, slots.weights)
}

///|
/// `sequence_weighted` of weights `WeightedSlots` already bounds.
fn[A] sequence_weighted_known(
  pats : Array[Pat[A]],
  weights : Array[Int32],
) -> Pat[A] {
  let pats = pats.copy()
  let map = TimeMap::weighted(weights)
  let signature = combine_signature(
    "weighted_sequence:\{weights.map(weight => "\{weight}").join(",")}",
    pats,
  )
  make_pat(
    (arc, out) => map.query_into(pats, arc, out),
    map.period(periods_lcm(pats.iter().map(pat => pat.metadata.period))),
    Opaque([]),
    Anonymous,
    signature,
    repeat_period=map.period(
      periods_lcm(pats.iter().map(pat => pat.metadata.repeat_period)),
    ),
  )
}

///|
fn[A] append_overlay(pat : Pat[A], result : Array[Pat[A]]) -> Unit {
  match pat.body {
    Silence =>
      match pat.metadata.scope {
        Anonymous => ()
        Material | Addressed(_) => result.push(pat)
      }
    Overlay(children) =>
      match pat.metadata.scope {
        Anonymous =>
          for child in children {
            append_overlay(child, result)
          }
        Material | Addressed(_) => result.push(pat)
      }
    Opaque(_) => result.push(pat)
  }
}

///|
pub fn[A] stack(pats : Array[Pat[A]]) -> Pat[A] {
  let normalized : Array[Pat[A]] = []
  for pat in pats {
    append_overlay(pat, normalized)
  }
  if normalized.is_empty() {
    return Pat::silence()
  }
  if normalized.length() == 1 {
    return normalized[0]
  }
  make_pat(
    fn(arc, out) {
      for pat in normalized {
        pat.query_into(arc, out)
      }
    },
    periods_lcm(normalized.iter().map(pat => pat.metadata.period)),
    Overlay(normalized),
    Anonymous,
    overlay_signature(normalized),
    repeat_period=periods_lcm(
      normalized.iter().map(pat => pat.metadata.repeat_period),
    ),
  )
}

///|
pub impl[A] Add for Pat[A] with fn add(self : Pat[A], other : Pat[A]) -> Pat[A] {
  stack([self, other])
}

///|
/// Keep events where `f(value)` returns `Some(new_value)`, discard the rest.
/// Preserves event timing (whole and part spans unchanged).
/// Callback content is unknown, so live edits are never skipped.
pub fn[A] Pat::filter_map(self : Pat[A], f : (A) -> A?) -> Pat[A] {
  self.filter_map_known(f, "")
}

///|
fn[A] Pat::filter_map_known(
  self : Pat[A],
  f : (A) -> A?,
  signature : String,
) -> Pat[A] {
  if self.body is Silence {
    return self
  }
  let inner = self
  let children = self.transform_children(p => p.filter_map_known(f, signature))
  let change = if signature == "" { "" } else { "filter:" + signature }
  make_pat(
    fn(arc, out) {
      let base = out.length()
      inner.query_into(arc, out)
      let mut write = base
      for i in base..<out.length() {
        let ev = out[i]
        if f(ev.value) is Some(new_value) {
          out[write] = { whole: ev.whole, part: ev.part, value: new_value, }
          write += 1
        }
      }
      out.truncate(write)
    },
    self.metadata.period,
    Opaque(children),
    self.metadata.scope,
    transformed_signature(self.entry_signature(), change),
    repeat_period=self.metadata.repeat_period,
  )
}

///|
fn[A, B] Pat::filter_map_payload(
  self : Pat[A],
  f : (A) -> B?,
  signature : String,
) -> Pat[B] {
  if self.body is Silence {
    return make_pat(
      fn(_arc, _out) { () },
      self.metadata.period,
      Silence,
      self.metadata.scope,
      self.metadata.content,
      repeat_period=self.metadata.repeat_period,
    )
  }
  let inner = self
  let children = self.transform_children(p => p.filter_map_payload(f, signature))
  let change = if signature == "" { "" } else { "filter:" + signature }
  let scratch : Array[Event[A]] = []
  make_pat(
    fn(arc, out) {
      let base = scratch.length()
      inner.query_into(arc, scratch)
      let end = scratch.length()
      for i in base..<end {
        let ev = scratch[i]
        if f(ev.value) is Some(new_value) {
          out.push({ whole: ev.whole, part: ev.part, value: new_value, })
        }
      }
      scratch.truncate(base)
    },
    self.metadata.period,
    Opaque(children),
    self.metadata.scope,
    transformed_signature(self.entry_signature(), change),
    repeat_period=self.metadata.repeat_period,
  )
}

///|
/// Bjorklund's algorithm: distribute `k` pulses across `n` steps as evenly
/// as possible, returning a `Bool[]` of length `n` with `k` `true` entries.
///
/// Algorithm: start with `k` front-groups of `[true]` and `n-k` back-groups
/// of `[false]`. Repeatedly merge front with back pair-wise (concatenating
/// each pair) until ≤ 1 trailing group remains. Concatenate front then
/// back to produce the final pattern.
///
/// Requires 1 ≤ k ≤ n (`EuclidRhythm`).
fn bjorklund(k : Int32, n : Int32) -> Array[Bool] {
  let mut front : Array[Array[Bool]] = Array::makei(k, _ => [true])
  let mut back : Array[Array[Bool]] = Array::makei(n - k, _ => [false])
  while back.length() > 1 {
    let pairs = if front.length() < back.length() {
      front.length()
    } else {
      back.length()
    }
    let new_front = Array::makei(pairs, i => front[i] + back[i])
    let new_back = if front.length() > pairs {
      front[pairs:].to_owned()
    } else {
      back[pairs:].to_owned()
    }
    front = new_front
    back = new_back
    if front.length() <= 1 {
      break
    }
  }
  front.flatten() + back.flatten()
}

///|
/// Repeat each discrete event `count` times inside its original whole time
/// span, dividing that span into `count` equal rational subspans while
/// preserving rests, simultaneous voices, event payloads, and continuous
/// events (`whole == None`).
pub fn[A] Pat::ply(self : Pat[A], count : PlyCount) -> Pat[A] {
  let n = count.value
  guard n > 1 && !(self.body is Silence) else { return self }
  let inner = self
  let n_rat = @time.Rational::from_int(n)
  let children = self.transform_children(p => p.ply(count))
  let scratch : Array[Event[A]] = []
  make_pat(
    fn(arc, out) {
      let base = scratch.length()
      inner.query_into(arc, scratch)
      let end = scratch.length()
      for i in base..<end {
        let ev = scratch[i]
        match ev.whole {
          None => out.push(ev)
          Some(whole) => {
            guard whole.end_.checked_sub(whole.begin) is Some(duration) &&
              duration.checked_div(n_rat) is Some(step) else {
              continue
            }
            let (k_start, first_begin) = if ev.part.begin > whole.begin {
              guard ev.part.begin.checked_sub(whole.begin) is Some(offset) &&
                offset.checked_div(step) is Some(ratio) else {
                continue
              }
              let k0 = ratio.floor()
              if k0 >= n.to_int64() {
                continue
              }
              let k_idx = k0.to_int().max(0)
              guard step.checked_mul(@time.Rational::from_int(k_idx))
                is Some(shift) &&
                whole.begin.checked_add(shift) is Some(sb) else {
                continue
              }
              (k_idx, sb)
            } else {
              (0, whole.begin)
            }
            let mut sub_begin = first_begin
            for k in k_start..<n {
              if sub_begin >= ev.part.end_ {
                break
              }
              let sub_end = if k == n - 1 {
                whole.end_
              } else {
                match sub_begin.checked_add(step) {
                  Some(next) => next
                  None => break
                }
              }
              let sub_whole = TimeSpan(sub_begin, sub_end)
              if sub_whole.intersect(ev.part) is Some(sub_part) {
                out.push({
                  whole: Some(sub_whole),
                  part: sub_part,
                  value: ev.value,
                })
              }
              sub_begin = sub_end
            }
          }
        }
      }
      scratch.truncate(base)
    },
    self.metadata.period,
    Opaque(children),
    self.metadata.scope,
    transformed_signature(self.entry_signature(), "ply:\{n}"),
    repeat_period=self.metadata.repeat_period,
  )
}

///|
/// Play `self` on the steps of `rhythm` that sound; the others are silent.
/// Each step occupies `1/steps` of the cycle.
pub fn[A] Pat::euclid(self : Pat[A], rhythm : EuclidRhythm) -> Pat[A] {
  sequence(rhythm.onsets().map(on => if on { self } else { Pat::silence() }))
}

///|
/// Deterministic per-event pseudo-random in `[0, 1)`. Same `(num, den, seed)`
/// always produces the same value, so `degrade_by` is reproducible across
/// queries of the same arc — required for live coding (no audible glitch
/// when the worklet re-queries a cycle that was already partly scheduled).
fn hash_unit(num : Int64, den : Int64, seed : Int32) -> Double {
  let n = num.to_double()
  let d = den.to_double()
  let s = seed.to_double()
  let v = @math.sin(n * 12.9898 + d * 78.233 + s * 37.719) * 43758.5453
  let frac = v - v.floor()
  if frac < 0.0 {
    frac + 1.0
  } else {
    frac
  }
}

///|
/// Drop each event with probability `p`. The drop decision is deterministic
/// per `(event.whole.begin, seed)` so multiple queries of the same arc
/// produce identical event sets.
///
/// `seed` lets users decorrelate two `degrade_by` instances that would
/// otherwise drop the same events.
///
/// `bd?` in mini-notation is sugar for `degrade_by(0.5)`.
pub fn[A] Pat::degrade_by(
  self : Pat[A],
  p : Probability,
  seed~ : Int32 = 42,
) -> Pat[A] {
  guard !(self.body is Silence) else { return self }
  let prob = p.value
  let inner = self
  let children = self.transform_children(pattern_member => {
    pattern_member.degrade_by(p, seed~)
  })
  make_pat(
    fn(arc, out) {
      let base = out.length()
      inner.query_into(arc, out)
      let mut write = base
      for i in base..<out.length() {
        let ev = out[i]
        let key = match ev.whole {
          Some(w) => w.begin
          None => ev.part.begin
        }
        if hash_unit(key.num, key.den, seed) >= prob {
          if write != i {
            out[write] = ev
          }
          write += 1
        }
      }
      out.truncate(write)
    },
    self.metadata.period,
    Opaque(children),
    self.metadata.scope,
    transformed_signature(self.entry_signature(), "degrade:\{prob}:\{seed}"),
    repeat_period=if prob == 0.0 || prob == 1.0 {
      self.metadata.repeat_period
    } else {
      None
    },
  )
}

///|
/// Apply an arbitrary callback every n source cycles. Its content is unknown.
pub fn[A] every(
  n : @time.CycleCount,
  f : (Pat[A]) -> Pat[A],
  pat : Pat[A],
) -> Pat[A] {
  every_branch(n, pat, f(pat), "")
}

///|
fn[A] every_branch(
  n : @time.CycleCount,
  inner : Pat[A],
  transformed : Pat[A],
  signature : String,
) -> Pat[A] {
  if signature != "" && inner.body is Silence && transformed.body is Silence {
    return inner
  }
  let n64 = n.count().to_int64()
  make_pat(
    fn(arc, out) {
      let mut cycle = arc.begin.floor()
      while arc.end_.compare_fraction(cycle, 1L) > 0 {
        if add_i64_overflows(cycle, 1L) {
          break
        }
        let next_cycle = cycle + 1L
        let cycle_arc = TimeSpan(
          @time.Rational(cycle, 1L),
          @time.Rational(next_cycle, 1L),
        )
        if cycle_arc.intersect(arc) is Some(piece) {
          // Double-mod to handle negative cycle numbers correctly
          let rem = (cycle % n64 + n64) % n64
          if rem == 0L {
            transformed.query_into(piece, out)
          } else {
            inner.query_into(piece, out)
          }
        }
        cycle = next_cycle
      }
    },
    inner.metadata.period,
    Opaque([]),
    inner.metadata.scope,
    transformed_signature(
      inner.entry_signature(),
      if signature == "" {
        ""
      } else {
        "every:\{n.count()}:" + signature
      },
    ),
    repeat_period=if n.count() == 1 {
      transformed.metadata.repeat_period.bind(p => p.lcm(Period::one()))
    } else {
      periods_lcm([|
        Some(Period::whole(n)),
        inner.metadata.repeat_period,
        transformed.metadata.repeat_period,
      |])
    },
  )
}

///|
pub extend Pat with Add::{add}
