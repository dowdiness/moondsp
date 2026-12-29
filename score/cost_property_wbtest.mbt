///|
/// A pattern and the cost `score` derives for it, built by the same rule.
priv struct Costed {
  pat : @pattern.Pat[Int32]
  cost : NodeCost
}

///|
let costed_scales : ReadOnlyArray[(Int64, Int64)] = [
  (2, 1),
  (3, 2),
  (2, 3),
  (1, 3),
  (5, 4),
]

///|
/// Apply one operation, chosen and parameterized by `raw`, to the newest
/// pattern in `items`, or combine the two newest.
fn apply_costed(items : Array[Costed], raw : Int32) -> Unit raise {
  let code = raw & 0x3FFFFFFF
  let op = code % 18
  let k = code / 18
  guard items.pop() is Some(top) else {
    items.push({ pat: @pattern.Pat::pure(k), cost: NodeCost::pure().layers(1), })
    return
  }
  let count = @time.CycleCount(k % 4 + 2)
  let next : Costed = match op {
    0 | 1 => {
      let (n, d) = costed_scales[k % costed_scales.length()]
      let scale = @pattern.TimeScale(@time.Rational(n, d))
      {
        pat: top.pat.fast(scale),
        cost: top.cost.map_time(TimeGeom::for_scale(scale)),
      }
    }
    2 => { pat: top.pat.rev(), cost: top.cost.map_time(MirrorCycles), }
    3 =>
      {
        pat: top.pat.iter(count),
        cost: top.cost.map_time(RotateCycles(count=count.count)),
      }
    4 => {
      let delta = @time.Rational((k % 5 + 1).to_int64(), 8L)
      {
        pat: top.pat.late(delta),
        cost: top.cost.map_time(
          TimeGeom::Affine(scale=@time.Rational::from_int(1), origin=delta),
        ),
      }
    }
    5 => {
      let scramble = @pattern.Scramble(k % 4 + 2)
      {
        pat: top.pat.scramble(scramble),
        cost: top.cost.map_time(ScrambleSlots(slots=scramble.slots)),
      }
    }
    6 => {
      let ply = @pattern.PlyCount(k % 3 + 2)
      { pat: top.pat.ply(ply), cost: top.cost.plied(ply).layers(1), }
    }
    7 => {
      let rhythm = @rhythm.Rhythm::euclid(pulses=k % 4 + 1, steps=5)
      { pat: top.pat.euclid(rhythm), cost: top.cost.euclid(rhythm), }
    }
    8 =>
      {
        pat: top.pat.degrade_by(@pattern.Probability(0.5), seed=k % 7),
        cost: top.cost.layers(2),
      }
    9 => {
      let span = @time.CycleLoop(k % 3, cycles=@time.CycleCount(k % 2 + 1))
      {
        pat: top.pat.loop_cycle(span),
        cost: top.cost.map_time(LoopCycles(span~)),
      }
    }
    _ => {
      let other = items
        .pop()
        .unwrap_or({
          pat: @pattern.Pat::pure(k),
          cost: NodeCost::pure().layers(1),
        })
      match op {
        10 | 11 =>
          {
            pat: @pattern.sequence([top.pat, other.pat, @pattern.Pat::silence()]),
            cost: NodeCost::sequenced([top.cost, other.cost, NodeCost::silent()]),
          }
        12 => {
          let weights = [k % 3 + 1, k % 5 + 1]
          {
            pat: @pattern.sequence_weighted(
              @pattern.WeightedSlots([
                (top.pat, weights[0]),
                (other.pat, weights[1]),
              ]),
            ),
            cost: NodeCost::weighted([top.cost, other.cost], weights),
          }
        }
        13 | 14 =>
          {
            pat: @pattern.stack([top.pat, other.pat]),
            cost: NodeCost::stacked([top.cost, other.cost]).layers(2),
          }
        15 => {
          let branches = every_branch_costs(top.cost, other.cost)
          {
            pat: @pattern.every(count, _ => other.pat, top.pat),
            cost: (branches.base | branches.changed).per_cycle().layers(1),
          }
        }
        16 =>
          {
            pat: top.pat.merge_values(other.pat, (a, _) => a),
            cost: top.cost.merged_at_onset(other.cost.layers(1)),
          }
        _ =>
          {
            pat: top.pat.retrigger_structure(other.pat),
            cost: top.cost.retriggered_by(other.cost),
          }
      }
    }
  }
  items.push(next)
}

///|
/// Whether every query of `item` returns no more events, does no more work,
/// nests no deeper and grows exact times no further than its cost bounds
/// (ADR-0039). Only debug builds measure more than the event count. A query
/// whose exact time overflows has nothing to compare.
fn cost_holds(item : Costed) -> Bool {
  for
    width in [
      @time.Rational(1L, 90L),
      @time.Rational(2L, 45L),
      @time.Rational(1L, 3L),
      @time.Rational(1L, 1L),
      @time.Rational(3L, 2L),
    ] {
    let w = width.to_double()
    let anywhere = item.cost.to_query_cost(w)
    let from_start = item.cost.to_query_cost(w, from_cycle_start=true)
    for origin in [@time.Rational(0L, 1L), @time.Rational(1L, 7L)] {
      let mut start = origin
      while start < origin + @time.Rational(2L, 1L) {
        let arc = @time.Span(start, start + width)
        start = start + width
        let bound = if arc.start.denominator == 1L {
          from_start
        } else {
          anywhere
        }
        let common = arc.start.denominator /
          @clock_grid.gcd(arc.start.denominator, arc.end.denominator) *
          arc.end.denominator
        // `iter` also moves a time by less than one cycle.
        let own = (arc.end.numerator * (common / arc.end.denominator) +
        2L * common).to_double()
        let (events, metrics) = @query_metrics.measure(() => {
          item.pat.query(arc).length()
        }) catch {
          @pattern.TimeOverflow => continue
        }
        if events.to_double() > bound.events {
          println(
            "over bound at \{arc.start.numerator}/\{arc.start.denominator} width \{w}: " +
            "events \{events} > \{bound.events}",
          )
          return false
        }
        if metrics is Some(metrics) &&
          (
            metrics.work.to_double() > bound.work ||
            metrics.max_depth > bound.depth ||
            metrics.max_time_magnitude.to_double() / own > bound.magnitude
          ) {
          println(
            "over bound at \{arc.start.numerator}/\{arc.start.denominator} width \{w}: " +
            "work \{metrics.work} > \{bound.work} " +
            "or depth \{metrics.max_depth} > \{bound.depth} " +
            "or growth \{metrics.max_time_magnitude.to_double() / own} > \{bound.magnitude}",
          )
          return false
        }
      }
    }
  }
  true
}

///|
fn cost_holds_for(ops : Array[Int32]) -> Bool raise {
  let items : Array[Costed] = []
  // Bounded compositions keep each run quick.
  for raw in ops[:ops.length().min(12)] {
    apply_costed(items, raw)
    if raw % 5 == 0 {
      items.push({
        pat: @pattern.Pat::pure(raw),
        cost: NodeCost::pure().layers(1),
      })
    }
  }
  for item in items {
    if !cost_holds(item) {
      return false
    }
  }
  true
}

///|
test "no query costs more than the cost its operations derive" {
  @qc.quick_check_fn_error(cost_holds_for, max_success=200)
}

///|
test "a slice of a chord and a scrambled uneven sequence stay within their cost" {
  let leaf = NodeCost::pure().layers(1)
  let chord : Costed = {
    pat: @pattern.stack([
      @pattern.Pat::pure(1),
      @pattern.Pat::pure(2),
      @pattern.Pat::pure(3),
    ]),
    cost: NodeCost::stacked([leaf, leaf, leaf]).layers(2),
  }
  assert_true(
    cost_holds({
      pat: chord.pat.retrigger_structure(
        @pattern.sequence([@pattern.Pat::pure(()), @pattern.Pat::pure(())]),
      ),
      cost: chord.cost.retriggered_by(NodeCost::sequenced([leaf, leaf])),
    }),
  )
  let scramble = @pattern.Scramble(3)
  let weights = [5, 6, 5]
  assert_true(
    cost_holds({
      pat: @pattern.sequence_weighted(
        @pattern.WeightedSlots([
          (@pattern.Pat::pure(1), 5),
          (@pattern.Pat::pure(2), 6),
          (@pattern.Pat::pure(3), 5),
        ]),
      ).scramble(scramble),
      cost: NodeCost::weighted([leaf, leaf, leaf], weights).map_time(
        ScrambleSlots(slots=scramble.slots),
      ),
    }),
  )
}

///|
test "notes cut from one wider than a cycle stay within their cost" {
  // A note of 5 cycles becomes 7. Cycle 2 holds the ends of two and so meets
  // three of them, though 7/5 is the share of a cycle. Cycle 2 repeats.
  let five = @pattern.TimeScale(@time.Rational(1L, 5L))
  let seven = @pattern.PlyCount(7)
  let span = @time.CycleLoop(2, cycles=@time.CycleCount(1))
  let pat = @pattern.Pat::pure(1).fast(five).ply(seven).loop_cycle(span)
  let cost = NodeCost::pure()
    .layers(1)
    .map_time(TimeGeom::for_scale(five))
    .plied(seven)
    .layers(1)
    .map_time(LoopCycles(span~))
  let cycle = @time.Span(@time.Rational(0L, 1L), @time.Rational(1L, 1L))
  assert_eq(pat.query(cycle).length(), 3)
  assert_true(cost_holds({ pat, cost, }))
}

///|
test "merging a dense provider stays within its cost, whole or cut" {
  let voices = Array::makei(12, i => @pattern.Pat::pure(i))
  let voice_costs = Array::make(12, NodeCost::pure())
  let provider = @pattern.stack(voices)
  // `stack` is one query layer over its members.
  let provider_cost = NodeCost::stacked(voice_costs).layers(1)
  assert_true(
    cost_holds({
      pat: @pattern.Pat::pure(1).merge_values(provider, (a, _) => a),
      cost: NodeCost::pure().merged_at_onset(provider_cost),
    }),
  )
  // Each repeat's onset is a finer time, which the provider queries again.
  let four = @pattern.PlyCount(4)
  let seventh = @pattern.TimeScale(@time.Rational(7L, 5L))
  assert_true(
    cost_holds({
      pat: @pattern.Pat::pure(1)
      .ply(four)
      .merge_values(@pattern.Pat::pure(2).fast(seventh), (a, _) => a),
      cost: NodeCost::pure()
      .plied(four)
      .merged_at_onset(NodeCost::pure().map_time(TimeGeom::for_scale(seventh))),
    }),
  )
}
