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
    map.period(periods_lcm(pats.iter().map(pat => pat.period))),
    Query,
    repeat=map.repeat(Repeat::all(pats.iter().map(pat => pat.repeat))),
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
  make_pat(
    (arc, out) => map.query_into(pats, arc, out),
    map.period(periods_lcm(pats.iter().map(pat => pat.period))),
    Query,
    repeat=map.repeat(Repeat::all(pats.iter().map(pat => pat.repeat))),
  )
}

///|
fn[A] append_stack(pat : Pat[A], result : Array[Pat[A]]) -> Unit {
  match pat.shape {
    Silence => ()
    Stack(children) =>
      for child in children {
        append_stack(child, result)
      }
    Query => result.push(pat)
  }
}

///|
pub fn[A] stack(pats : Array[Pat[A]]) -> Pat[A] {
  let normalized : Array[Pat[A]] = []
  for pat in pats {
    append_stack(pat, normalized)
  }
  if normalized.is_empty() {
    return Pat::silence()
  }
  if normalized.length() == 1 {
    return normalized[0]
  }
  make_pat(
    (arc, out) => {
      for pat in normalized {
        pat.query_into(arc, out)
      }
    },
    periods_lcm(normalized.iter().map(pat => pat.period)),
    Stack(normalized),
    repeat=Repeat::all(normalized.iter().map(pat => pat.repeat)),
  )
}

///|
pub impl[A] Add for Pat[A] with fn add(self : Pat[A], other : Pat[A]) -> Pat[A] {
  stack([self, other])
}

///|
/// Keep events where `f(value)` returns `Some(new_value)`, discard the rest.
/// Preserves event timing (whole and part spans unchanged).
pub fn[A] Pat::filter_map(self : Pat[A], f : (A) -> A?) -> Pat[A] {
  if self.shape is Silence {
    return self
  }
  let inner = self
  make_pat(
    (arc, out) => {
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
    self.period,
    Query,
    repeat=self.repeat,
  )
}

///|
/// Repeat each discrete event `count` times inside its original whole time
/// span, dividing that span into `count` equal rational subspans while
/// preserving rests, simultaneous voices, event payloads, and continuous
/// events (`whole == None`).
pub fn[A] Pat::ply(self : Pat[A], count : PlyCount) -> Pat[A] {
  let n = count.value
  guard n > 1 && !(self.shape is Silence) else { return self }
  let inner = self
  let n_rat = @time.Rational::from_int(n)
  let scratch : Array[Event[A]] = []
  make_pat(
    (arc, out) => {
      let base = scratch.length()
      defer scratch.truncate(base)
      inner.query_into(arc, scratch)
      for ev in scratch[base:] {
        guard ev.whole is Some(whole) else {
          out.push(ev)
          continue
        }
        let step = whole.end.sub_checked(whole.start).div_checked(n_rat) catch {
            _ => raise TimeOverflow
          }
        let (k_start, first_begin) = if ev.part.start > whole.start {
          let ratio = ev.part.start.sub_checked(whole.start).div_checked(step) catch {
              _ => raise TimeOverflow
            }
          let k0 = ratio.floor()
          if k0 >= n.to_int64() {
            continue
          }
          let k_idx = k0.to_int().max(0)
          let sb = whole.start.add_checked(
            step.mul_checked(@time.Rational::from_int(k_idx)),
          ) catch {
            _ => raise TimeOverflow
          }
          (k_idx, sb)
        } else {
          (0, whole.start)
        }
        for k = k_start, sub_begin = first_begin; k < n &&
           sub_begin < ev.part.end; {
          let sub_end = if k == n - 1 {
            whole.end
          } else {
            sub_begin.add_checked(step) catch {
              _ => raise TimeOverflow
            }
          }
          let sub_whole = @time.Span(sub_begin, sub_end)
          if sub_whole.overlap(ev.part) is Some(sub_part) {
            out.push({
              whole: Some(sub_whole),
              part: sub_part,
              value: ev.value,
            })
          }
          continue k + 1, sub_end
        }
      }
    },
    self.period,
    Query,
    repeat=self.repeat,
  )
}

///|
/// Play `self` on the steps of `rhythm` that sound; the others are silent.
/// Each step occupies `1/steps` of the cycle.
pub fn[A] Pat::euclid(self : Pat[A], rhythm : @rhythm.Rhythm) -> Pat[A] {
  guard !rhythm.is_silent() else { return Pat::silence() }
  sequence(
    Array::makei(rhythm.steps(), i => {
      if rhythm[i] {
        self
      } else {
        Pat::silence()
      }
    }),
  )
}

///|
/// Drop each event with probability `p`. The drop decision is deterministic
/// per `(event.whole.start, seed)` so multiple queries of the same arc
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
  guard !(self.shape is Silence) else { return self }
  let prob = p.value
  let threshold = (prob * 9007199254740992.0).ceil().to_uint64()
  let inner = self
  make_pat(
    (arc, out) => {
      let base = out.length()
      inner.query_into(arc, out)
      let mut write = base
      for i in base..<out.length() {
        let ev = out[i]
        let key = match ev.whole {
          Some(w) => w.start
          None => ev.part.start
        }
        if @random.draw_pair_u53(
            seed~,
            first=key.numerator,
            second=key.denominator,
          ) >=
          threshold {
          if write != i {
            out[write] = ev
          }
          write += 1
        }
      }
      out.truncate(write)
    },
    self.period,
    Query,
    repeat=if prob == 0.0 || prob == 1.0 {
      self.repeat
    } else {
      self.repeat.varying()
    },
  )
}

///|
/// Apply `f` every `n` cycles.
pub fn[A] every(
  n : @time.CycleCount,
  f : (Pat[A]) -> Pat[A],
  pat : Pat[A],
) -> Pat[A] {
  let transformed = f(pat)
  if pat.shape is Silence && transformed.shape is Silence {
    return pat
  }
  let n64 = n.count.to_int64()
  make_pat(
    (arc, out) => {
      let mut cycle = arc.start.floor()
      while arc.end > @time.Rational::from_int64(cycle) {
        let next_cycle = cycle + 1L
        let cycle_arc = @time.Span(
          @time.Rational(cycle, 1L),
          @time.Rational(next_cycle, 1L),
        )
        if cycle_arc.overlap(arc) is Some(piece) {
          // Double-mod to handle negative cycle numbers correctly
          let rem = (cycle % n64 + n64) % n64
          if rem == 0L {
            transformed.query_into(piece, out)
          } else {
            pat.query_into(piece, out)
          }
        }
        cycle = next_cycle
      }
    },
    pat.period,
    Query,
    repeat=if n.count == 1 {
      Repeat::every(Period::one()) & transformed.repeat
    } else {
      Repeat::every(Period::whole(n)) & pat.repeat & transformed.repeat
    },
  )
}

///|
pub extend Pat with Add::{add}
