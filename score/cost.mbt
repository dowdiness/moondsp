///|
/// Direct O(V + E) query-cost and culprit-attribution analysis over `PatternExpr`
/// DAGs, sharing the pure `@pattern.NodeCost` / `SignalCost` / `CostShares`
/// algebra directly on `PatternExpr`.

///|
fn structure_node_cost(
  structure : PatternStructure[@pattern.NodeCost],
) -> @pattern.NodeCost {
  match structure {
    Silence => @pattern.NodeCost::silent()
    Sequence(items) => @pattern.NodeCost::sequenced(items.iter().collect())
    Stack([only]) => only
    Stack(items) =>
      @pattern.NodeCost::stacked(
        @pattern.shift_sibling_costs(items.iter().collect()),
      ).layers(2)
    Weighted(slots) =>
      @pattern.NodeCost::weighted(slots.members(), slots.weights())
    Reverse(child) => child.mirrored()
    Fast(child, scale) => child.scaled(scale)
    Slow(child, scale) => child.slowed(scale)
    Shift(child, delta) => child.shifted(delta)
    Iter(child, cycles) => child.rotated(cycles)
    LoopCycle(child, span) => child.looped(span)
    Scramble(child, scramble) => child.scrambled(scramble)
    Ply(child, count) => child.plied(count).layers(1)
    Euclid(child, rhythm) => child.euclid(rhythm)
    Degrade(child, _, _) => child.layers(2)
    Every(base, changed, _) => {
      let (_, b, ch) = @pattern.every_branch_costs(base, changed)
      (b | ch).per_cycle().layers(1)
    }
  }
}

///|
fn structure_signal_cost(
  structure : PatternStructure[@pattern.SignalCost],
) -> @pattern.SignalCost {
  match structure {
    Silence => @pattern.SignalCost::leaf()
    Sequence(items) => @pattern.SignalCost::sequenced(items.iter().collect())
    Stack([only]) => only
    Stack(items) => @pattern.SignalCost::stacked(items.iter().collect())
    Weighted(slots) =>
      @pattern.SignalCost::weighted(slots.members(), slots.weights())
    Reverse(child) => child.mirrored()
    Fast(child, scale) => child.scaled(scale)
    Slow(child, scale) => child.slowed(scale)
    Shift(child, delta) => child.shifted(delta)
    Iter(child, cycles) => child.rotated(cycles)
    LoopCycle(child, span) => child.looped(span)
    Scramble(child, scramble) => child.scrambled(scramble)
    Ply(child, _) => child
    Euclid(child, rhythm) => child.euclid(rhythm)
    Degrade(child, _, _) => child.layer()
    Every(base, changed, _) => base.every(changed)
  }
}

///|
fn control_tree_signal_cost(
  tree : PatternTree[ControlInput],
  control : ScoreControl,
) -> @pattern.SignalCost {
  let key_count = control.keys().length()
  tree.fold(combine=structure_signal_cost, leaf=input => {
    match input {
      Value(_) => @pattern.SignalCost::leaf()
      Signal(_, low=_, high=_, rate~) => {
        let base = if key_count <= 1 {
          @pattern.SignalCost::leaf()
        } else {
          @pattern.SignalCost::stacked(
            Array::make(key_count, @pattern.SignalCost::leaf()),
          )
        }
        if rate == @pattern.TimeScale::unit() {
          base
        } else {
          base.scaled(rate)
        }
      }
    }
  })
}

///|
fn[A] is_single_leaf_tree(tree : PatternTree[A]) -> Bool {
  match tree {
    Leaf(_) => true
    Combine(Stack([only])) => is_single_leaf_tree(only)
    _ => false
  }
}

///|
fn[A] atom_tree_node_cost(tree : PatternTree[A]) -> @pattern.NodeCost {
  tree.fold(combine=structure_node_cost, leaf=_ => {
    @pattern.NodeCost::pure().layers(1)
  })
}

///|
/// `root` and all that it plays, each once, with what a node plays before it.
/// It takes no call stack, so a long chain of `let`s is fine.
fn PatternExpr::children_first(root : PatternExpr) -> Array[PatternExpr] {
  let order : Array[PatternExpr] = []
  let seen : Set[PatternExpr] = Set([])
  let pending = [(root, false)]
  while pending.pop() is Some((expr, children_done)) {
    if children_done {
      order.push(expr)
    } else if seen.insert_and_check(expr) {
      pending.push((expr, true))
      expr.each_child(child => pending.push((child, false)))
    }
  }
  order
}

///|
fn expr_node_cost_table(
  root : PatternExpr,
  anchors : SourceAnchors?,
) -> (Map[PatternExpr, @pattern.NodeCost], @pattern.NodeCost) {
  let costs : Map[PatternExpr, @pattern.NodeCost] = Map([])
  for expr in root.children_first() {
    let raw = match expr.kind {
      Play(_) => @pattern.NodeCost::pure().layers(1)
      Chord(_, notes) =>
        @pattern.NodeCost::stacked(
          Array::make(notes.length(), @pattern.NodeCost::pure().layers(1)),
        ).layers(2)
      Reference(_, target, ..) => costs[target].layers(1)
      Combine(structure) =>
        structure_node_cost(structure.map(child => costs[child]))
      Jux(base, changed) => {
        let (_, base_panned, changed_panned) = @pattern.jux_branch_costs(
          costs[base],
          costs[changed],
        )
        (base_panned + changed_panned).layers(2)
      }
      Instruments(base, voices) =>
        if is_single_leaf_tree(voices) {
          costs[base].layers(1)
        } else {
          costs[base].merged_at_onset(atom_tree_node_cost(voices).layers(2))
        }
      Slice(base, indices, _) =>
        costs[base].retriggered_by(atom_tree_node_cost(indices).layers(1))
      SetControl(base, _, _) =>
        costs[base].merged_control(@pattern.SignalCost::leaf())
      ModulateControl(base, values, control) =>
        costs[base].merged_control(control_tree_signal_cost(values, control))
    }
    let has_frame = anchors.bind(a => a.frame_for(expr)) is Some(_)
    costs[expr] = raw.shifted_if(has_frame)
  }
  (costs, costs[root])
}

///|
fn PatternExpr::is_delegatable_wrapper(self : PatternExpr) -> Bool {
  let mut cursor = self
  let mut at_root = true
  while true {
    match cursor.kind {
      Reference(_, _, ..) => return at_root
      Combine(Stack([only])) => cursor = only
      Combine(Stack(_)) => return true
      SetControl(child, _, _)
      | ModulateControl(child, _, _)
      | Slice(child, _, _)
      | Instruments(child, _) => {
        cursor = child
        at_root = false
      }
      _ => return false
    }
  }
  false
}

///|
fn expr_shift_flags(
  children : ArrayView[PatternExpr],
  memo : Map[PatternExpr, @pattern.NodeCost],
) -> Array[Bool] {
  let mut earlier_buses = false
  let flags : Array[Bool] = []
  for child in children {
    let has_buses = match memo.get(child) {
      Some(cost) => cost.has_buses()
      None => false
    }
    flags.push(earlier_buses && has_buses)
    if has_buses {
      earlier_buses = true
    }
  }
  flags
}

///|
/// What one query `width` cycles wide of this `PatternExpr` may cost; with
/// `from_cycle_start`, a query that begins on a cycle boundary.
#internal(score_compilation)
pub fn PatternExpr::query_cost(
  self : PatternExpr,
  width : Double,
  from_cycle_start~ : Bool = false,
  anchors? : SourceAnchors,
) -> @pattern.QueryCost {
  let (_, root_cost) = expr_node_cost_table(self, anchors)
  root_cost.to_query_cost(width, from_cycle_start~)
}

///|
priv enum CostShareOp {
  Identity
  Layers(Int32)
  MapCost((@pattern.NodeCost) -> @pattern.NodeCost)
  RefDelegate(@identity.PatternNodeId, String?, PatternExpr, Double)
  JuxSum(Bool)
  EveryMax(Bool)
  StackSum(ReadOnlyArray[PatternExpr], Array[Bool], Double)
  StackMax(Int32, Int32, PatternExpr, Bool, Double)
}

///|
priv enum CostShareFrame {
  Eval(PatternExpr, Double, Bool)
  Apply(PatternExpr, Bool, CostShareOp)
}

///|
/// Attribute `metric` at query width `width` across named `Reference` nodes and
/// unnamed `Stack` branches in this `PatternExpr`.
#internal(score_compilation)
pub fn PatternExpr::cost_shares(
  self : PatternExpr,
  metric : @pattern.QueryCostMetric,
  width : Double,
  from_cycle_start~ : Bool = false,
  anchors? : SourceAnchors,
) -> ReadOnlyArray[(@pattern.CostCulprit[PatternExpr], Double)] {
  let (memo, _) = expr_node_cost_table(self, anchors)
  let share_memo : Map[PatternExpr, @pattern.CostShares[PatternExpr]] = Map([])
  let frames : Array[CostShareFrame] = [Eval(self, width, true)]
  let results : Array[@pattern.CostShares[PatternExpr]] = []
  fn finish(
    expr : PatternExpr,
    delegate : Bool,
    raw : @pattern.CostShares[PatternExpr],
  ) -> Unit {
    let has_frame = anchors.bind(a => a.frame_for(expr)) is Some(_)
    let result = if has_frame { raw.layers(1) } else { raw }
    if delegate {
      share_memo[expr] = result
    }
    results.push(result)
  }
  while frames.pop() is Some(frame) {
    match frame {
      Eval(expr, w, delegate) => {
        if delegate && share_memo.get(expr) is Some(cached) {
          results.push(cached)
          continue
        }
        match expr.kind {
          Play(_) | Chord(_, _) | Combine(Silence) =>
            finish(expr, delegate, @pattern.CostShares::empty())
          Reference(site, target, label~) =>
            if delegate && target.is_delegatable_wrapper() {
              frames.push(
                Apply(expr, delegate, RefDelegate(site, label, target, w)),
              )
              frames.push(Eval(target, w, true))
            } else {
              let ref_cost = memo[target].layers(1)
              let resolved = if ref_cost.metric_value(
                  metric, w, from_cycle_start,
                ) >
                0.0 {
                @pattern.CostShares::single(Reference(site, label~), ref_cost)
              } else {
                @pattern.CostShares::empty()
              }
              finish(expr, delegate, resolved)
            }
          SetControl(child, _, _) => {
            let signal = @pattern.SignalCost::leaf()
            frames.push(
              Apply(
                expr,
                delegate,
                MapCost(cost => cost.merged_control(signal)),
              ),
            )
            frames.push(Eval(child, w, delegate))
          }
          ModulateControl(child, values, control) => {
            let signal = control_tree_signal_cost(values, control)
            frames.push(
              Apply(
                expr,
                delegate,
                MapCost(cost => cost.merged_control(signal)),
              ),
            )
            frames.push(Eval(child, w, delegate))
          }
          Instruments(child, voices) => {
            let op = if is_single_leaf_tree(voices) {
              Layers(1)
            } else {
              let voice_cost = atom_tree_node_cost(voices).layers(2)
              MapCost(cost => cost.merged_at_onset(voice_cost))
            }
            frames.push(Apply(expr, delegate, op))
            frames.push(Eval(child, w, delegate))
          }
          Slice(child, indices, _) => {
            let trigger = atom_tree_node_cost(indices).layers(1)
            frames.push(
              Apply(
                expr,
                delegate,
                MapCost(cost => cost.retriggered_by(trigger)),
              ),
            )
            frames.push(Eval(child, w, delegate))
          }
          Jux(base, changed) => {
            let pan = @pattern.NodeCost::pure()
            let (shift_changed, base_panned, changed_panned) = @pattern.jux_branch_costs(
              memo[base],
              memo[changed],
            )
            match metric {
              Events | Work => {
                frames.push(Apply(expr, delegate, JuxSum(shift_changed)))
                frames.push(Eval(changed, w, delegate))
                frames.push(Eval(base, w, delegate))
              }
              Depth | Magnitude =>
                if changed_panned.metric_value(metric, w, from_cycle_start) >
                  base_panned.metric_value(metric, w, from_cycle_start) {
                  frames.push(
                    Apply(
                      expr,
                      delegate,
                      MapCost(cost => {
                        cost
                        .shifted_if(shift_changed)
                        .merged_with(pan)
                        .layers(2)
                      }),
                    ),
                  )
                  frames.push(Eval(changed, w, delegate))
                } else {
                  frames.push(
                    Apply(
                      expr,
                      delegate,
                      MapCost(cost => cost.merged_with(pan).layers(2)),
                    ),
                  )
                  frames.push(Eval(base, w, delegate))
                }
            }
          }
          Combine(Fast(child, scale)) => {
            frames.push(
              Apply(expr, delegate, MapCost(cost => cost.scaled(scale))),
            )
            frames.push(Eval(child, w * scale.factor().to_double(), false))
          }
          Combine(Slow(child, scale)) => {
            frames.push(
              Apply(expr, delegate, MapCost(cost => cost.slowed(scale))),
            )
            frames.push(Eval(child, w / scale.factor().to_double(), false))
          }
          Combine(Reverse(child)) => {
            frames.push(Apply(expr, delegate, MapCost(cost => cost.mirrored())))
            frames.push(Eval(child, w, delegate))
          }
          Combine(Shift(child, delta)) => {
            frames.push(
              Apply(expr, delegate, MapCost(cost => cost.shifted(delta))),
            )
            frames.push(Eval(child, w, delegate && delta.is_integer()))
          }
          Combine(Iter(child, cycles)) => {
            frames.push(
              Apply(expr, delegate, MapCost(cost => cost.rotated(cycles))),
            )
            frames.push(Eval(child, w, delegate))
          }
          Combine(LoopCycle(child, span)) => {
            frames.push(
              Apply(expr, delegate, MapCost(cost => cost.looped(span))),
            )
            frames.push(Eval(child, w, delegate))
          }
          Combine(Scramble(child, scramble)) => {
            frames.push(
              Apply(expr, delegate, MapCost(cost => cost.scrambled(scramble))),
            )
            frames.push(Eval(child, w, delegate))
          }
          Combine(Ply(child, count)) => {
            frames.push(
              Apply(
                expr,
                delegate,
                MapCost(cost => cost.plied(count).layers(1)),
              ),
            )
            frames.push(Eval(child, w, delegate))
          }
          Combine(Degrade(child, _, _)) => {
            frames.push(Apply(expr, delegate, Layers(2)))
            frames.push(Eval(child, w, delegate))
          }
          Combine(Euclid(child, rhythm)) =>
            if rhythm.is_silent() {
              finish(expr, delegate, @pattern.CostShares::empty())
            } else {
              frames.push(
                Apply(expr, delegate, MapCost(cost => cost.euclid(rhythm))),
              )
              frames.push(Eval(child, w, delegate))
            }
          Combine(Every(base, changed, _)) => {
            let shift_changed = memo[base].has_buses() &&
              memo[changed].has_buses()
            frames.push(Apply(expr, delegate, EveryMax(shift_changed)))
            frames.push(Eval(changed, w, delegate))
            frames.push(Eval(base, w, delegate))
          }
          Combine(Sequence(children)) => {
            let count = children.length()
            let shifts = expr_shift_flags(children[:], memo)
            fn transform(
              idx : Int32,
              cost : @pattern.NodeCost,
            ) -> @pattern.NodeCost {
              @pattern.NodeCost::slot_of_sequence(
                count,
                idx,
                cost.shifted_if(shifts[idx]),
              )
            }
            match
              @pattern.heaviest_index(count, i => {
                memo
                .get(children[i])
                .map(cost => {
                  transform(i, cost).metric_value(metric, w, from_cycle_start)
                })
              }) {
              Some(idx) => {
                frames.push(
                  Apply(expr, delegate, MapCost(cost => transform(idx, cost))),
                )
                frames.push(Eval(children[idx], w, delegate))
              }
              None => finish(expr, delegate, @pattern.CostShares::empty())
            }
          }
          Combine(Weighted(slots)) => {
            let children = slots.members()
            let weights = slots.weights()
            let count = children.length()
            let shifts = expr_shift_flags(children[:], memo)
            fn transform(
              idx : Int32,
              cost : @pattern.NodeCost,
            ) -> @pattern.NodeCost {
              @pattern.NodeCost::slot_of_weighted(
                weights,
                idx,
                cost.shifted_if(shifts[idx]),
              )
            }
            match
              @pattern.heaviest_index(count, i => {
                memo
                .get(children[i])
                .map(cost => {
                  transform(i, cost).metric_value(metric, w, from_cycle_start)
                })
              }) {
              Some(idx) => {
                frames.push(
                  Apply(expr, delegate, MapCost(cost => transform(idx, cost))),
                )
                frames.push(Eval(children[idx], w, delegate))
              }
              None => finish(expr, delegate, @pattern.CostShares::empty())
            }
          }
          Combine(Stack([only])) => {
            frames.push(Apply(expr, delegate, Identity))
            frames.push(Eval(only, w, delegate))
          }
          Combine(Stack(children)) => {
            let shifts = expr_shift_flags(children[:], memo)
            match metric {
              Events | Work => {
                frames.push(
                  Apply(expr, delegate, StackSum(children, shifts, w)),
                )
                for i = children.length() - 1; i >= 0; i = i - 1 {
                  frames.push(Eval(children[i], w, delegate))
                }
              }
              Depth | Magnitude =>
                match
                  @pattern.heaviest_index(children.length(), i => {
                    memo
                    .get(children[i])
                    .map(cost => {
                      cost
                      .shifted_if(shifts[i])
                      .metric_value(metric, w, from_cycle_start)
                    })
                  }) {
                  Some(idx) => {
                    frames.push(
                      Apply(
                        expr,
                        delegate,
                        StackMax(
                          children.length(),
                          idx,
                          children[idx],
                          shifts[idx],
                          w,
                        ),
                      ),
                    )
                    frames.push(Eval(children[idx], w, delegate))
                  }
                  None => finish(expr, delegate, @pattern.CostShares::empty())
                }
            }
          }
        }
      }
      Apply(expr, delegate, op) => {
        let raw = match op {
          Identity => results.unsafe_pop()
          Layers(n) => results.unsafe_pop().layers(n)
          MapCost(f) => results.unsafe_pop().map_costs(f)
          RefDelegate(site, label, target, w) => {
            let inner = results.unsafe_pop()
            if inner.has_named_reference() {
              inner.reattribute_anonymous(Reference(site, label~)).layers(1)
            } else {
              let ref_cost = memo[target].layers(1)
              if ref_cost.metric_value(metric, w, from_cycle_start) > 0.0 {
                @pattern.CostShares::single(Reference(site, label~), ref_cost)
              } else {
                @pattern.CostShares::empty()
              }
            }
          }
          JuxSum(shift_changed) => {
            let pan = @pattern.NodeCost::pure()
            let changed_shares = results.unsafe_pop()
            let base_shares = results.unsafe_pop()
            let combined : Array[
              (@pattern.CostCulprit[PatternExpr], @pattern.NodeCost),
            ] = []
            for item in base_shares.entries() {
              combined.push((item.0, item.1.merged_with(pan)))
            }
            for item in changed_shares.entries() {
              combined.push(
                (item.0, item.1.shifted_if(shift_changed).merged_with(pan)),
              )
            }
            @pattern.CostShares::merge(combined).layers(2)
          }
          EveryMax(shift_changed) => {
            let changed_shares = results.unsafe_pop()
            let base_shares = results.unsafe_pop()
            base_shares
            .layers(1)
            .max_of(
              changed_shares.map_costs(cost => {
                cost.shifted_if(shift_changed).layers(2)
              }),
            )
            .map_costs(cost => cost.per_cycle().layers(1))
          }
          StackSum(children, shifts, w) => {
            let count = children.length()
            let base = results.length() - count
            let combined : Array[
              (@pattern.CostCulprit[PatternExpr], @pattern.NodeCost),
            ] = []
            for i in 0..<count {
              let child = children[i]
              let child_shares = results[base + i]
              let keep_inner = child_shares.has_named_reference() ||
                (count == 1 && !child_shares.is_empty())
              if keep_inner {
                let normalized = if count > 1 {
                  child_shares.reattribute_anonymous(StackBranch(expr, i + 1))
                } else {
                  child_shares
                }
                for item in normalized.entries() {
                  combined.push((item.0, item.1.shifted_if(shifts[i])))
                }
              } else if count > 1 {
                if memo.get(child) is Some(cost) &&
                  cost.metric_value(metric, w, from_cycle_start) > 0.0 {
                  combined.push(
                    (StackBranch(expr, i + 1), cost.shifted_if(shifts[i])),
                  )
                }
              }
            }
            results.truncate(base)
            @pattern.CostShares::merge(combined).layers(2)
          }
          StackMax(count, idx, child, shift, w) => {
            let child_shares = results.unsafe_pop()
            let keep_inner = child_shares.has_named_reference() ||
              (count == 1 && !child_shares.is_empty())
            if keep_inner {
              let normalized = if count > 1 {
                child_shares.reattribute_anonymous(StackBranch(expr, idx + 1))
              } else {
                child_shares
              }
              normalized.map_costs(cost => cost.shifted_if(shift).layers(2))
            } else if count > 1 &&
              memo.get(child) is Some(cost) &&
              cost.metric_value(metric, w, from_cycle_start) > 0.0 {
              @pattern.CostShares::single(
                StackBranch(expr, idx + 1),
                cost.shifted_if(shift).layers(2),
              )
            } else {
              @pattern.CostShares::empty()
            }
          }
        }
        finish(expr, delegate, raw)
      }
    }
  }
  results.unsafe_pop().evaluate(metric, width, from_cycle_start)
}
