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
fn expr_node_cost_table(
  root : PatternExpr,
  anchors : SourceAnchors?,
) -> Map[PatternExpr, @pattern.NodeCost] {
  root.fold_table((expr, eval) => {
    let raw = match expr.kind {
      Play(_) => @pattern.NodeCost::pure().layers(1)
      Chord(_, notes) =>
        @pattern.NodeCost::stacked(
          Array::make(notes.length(), @pattern.NodeCost::pure().layers(1)),
        ).layers(2)
      Reference(_, target, ..) => eval(target).layers(1)
      Combine(structure) => structure_node_cost(structure.map(eval))
      Jux(base, changed) => {
        let (_, base_panned, changed_panned) = @pattern.jux_branch_costs(
          eval(base),
          eval(changed),
        )
        (base_panned + changed_panned).layers(2)
      }
      Instruments(base, voices) =>
        if is_single_leaf_tree(voices) {
          eval(base).layers(1)
        } else {
          eval(base).merged_at_onset(atom_tree_node_cost(voices).layers(2))
        }
      Slice(base, indices, _) =>
        eval(base).retriggered_by(atom_tree_node_cost(indices).layers(1))
      SetControl(base, _, _) =>
        eval(base).merged_control(@pattern.SignalCost::leaf())
      ModulateControl(base, values, control) =>
        eval(base).merged_control(control_tree_signal_cost(values, control))
    }
    let has_frame = anchors.bind(a => a.frame_for(expr)) is Some(_)
    raw.shifted_if(has_frame)
  })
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
  expr_node_cost_table(self, anchors)[self].to_query_cost(
    width,
    from_cycle_start~,
  )
}

///|
priv enum CostShareOp {
  Identity
  Layers(Int32)
  MapCost((@pattern.NodeCost) -> @pattern.NodeCost)
  RefDelegate(@identity.PatternNodeId, String?, PatternExpr)
  JuxSum(Bool)
  EveryMax(Bool)
  StackSum(ReadOnlyArray[PatternExpr], Array[Bool])
  StackMax(Int32, PatternExpr, Bool)
}

///|
priv enum CostShareFrame {
  Eval(PatternExpr, Double, Bool)
  Apply(PatternExpr, Double, Bool, CostShareOp)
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
  let memo = expr_node_cost_table(self, anchors)
  // By the bits of the width: a pattern that is read faster has other costs.
  let share_memo : Map[
    (PatternExpr, Int64, Bool),
    @pattern.CostShares[PatternExpr],
  ] = Map([])
  let frames : Array[CostShareFrame] = [Eval(self, width, true)]
  let results : Array[@pattern.CostShares[PatternExpr]] = []
  fn finish(
    expr : PatternExpr,
    w : Double,
    delegate : Bool,
    raw : @pattern.CostShares[PatternExpr],
  ) -> Unit {
    let has_frame = anchors.bind(a => a.frame_for(expr)) is Some(_)
    let result = if has_frame { raw.layers(1) } else { raw }
    share_memo[(expr, w.reinterpret_as_int64(), delegate)] = result
    results.push(result)
  }
  fn stack_branch_shares(
    stack_expr : PatternExpr,
    idx : Int32,
    child : PatternExpr,
    child_shares : @pattern.CostShares[PatternExpr],
    w : Double,
  ) -> @pattern.CostShares[PatternExpr] {
    if child_shares.has_named_reference() {
      child_shares.reattribute_anonymous(StackBranch(stack_expr, idx + 1))
    } else if memo.get(child) is Some(cost) &&
      cost.metric_value(metric, w, from_cycle_start) > 0.0 {
      @pattern.CostShares::single(StackBranch(stack_expr, idx + 1), cost)
    } else {
      @pattern.CostShares::empty()
    }
  }
  while frames.pop() is Some(frame) {
    match frame {
      Eval(expr, w, delegate) => {
        if share_memo.get((expr, w.reinterpret_as_int64(), delegate))
          is Some(cached) {
          results.push(cached)
          continue
        }
        match expr.kind {
          Play(_) | Chord(_, _) | Combine(Silence) =>
            finish(expr, w, delegate, @pattern.CostShares::empty())
          Reference(site, target, label~) =>
            if delegate && target.is_delegatable_wrapper() {
              frames.push(
                Apply(expr, w, delegate, RefDelegate(site, label, target)),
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
              finish(expr, w, delegate, resolved)
            }
          SetControl(child, _, _) => {
            let signal = @pattern.SignalCost::leaf()
            frames.push(
              Apply(
                expr,
                w,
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
                w,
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
            frames.push(Apply(expr, w, delegate, op))
            frames.push(Eval(child, w, delegate))
          }
          Slice(child, indices, _) => {
            let trigger = atom_tree_node_cost(indices).layers(1)
            frames.push(
              Apply(
                expr,
                w,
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
                frames.push(Apply(expr, w, delegate, JuxSum(shift_changed)))
                frames.push(Eval(changed, w, delegate))
                frames.push(Eval(base, w, delegate))
              }
              Depth | Magnitude =>
                if changed_panned.metric_value(metric, w, from_cycle_start) >
                  base_panned.metric_value(metric, w, from_cycle_start) {
                  frames.push(
                    Apply(
                      expr,
                      w,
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
                      w,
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
              Apply(expr, w, delegate, MapCost(cost => cost.scaled(scale))),
            )
            frames.push(Eval(child, w * scale.factor().to_double(), false))
          }
          Combine(Slow(child, scale)) => {
            frames.push(
              Apply(expr, w, delegate, MapCost(cost => cost.slowed(scale))),
            )
            frames.push(Eval(child, w / scale.factor().to_double(), false))
          }
          Combine(Reverse(child)) => {
            frames.push(
              Apply(expr, w, delegate, MapCost(cost => cost.mirrored())),
            )
            frames.push(Eval(child, w, delegate))
          }
          Combine(Shift(child, delta)) => {
            frames.push(
              Apply(expr, w, delegate, MapCost(cost => cost.shifted(delta))),
            )
            frames.push(Eval(child, w, delegate && delta.is_integer()))
          }
          Combine(Iter(child, cycles)) => {
            frames.push(
              Apply(expr, w, delegate, MapCost(cost => cost.rotated(cycles))),
            )
            frames.push(Eval(child, w, delegate))
          }
          Combine(LoopCycle(child, span)) => {
            frames.push(
              Apply(expr, w, delegate, MapCost(cost => cost.looped(span))),
            )
            frames.push(Eval(child, w, delegate))
          }
          Combine(Scramble(child, scramble)) => {
            frames.push(
              Apply(
                expr,
                w,
                delegate,
                MapCost(cost => cost.scrambled(scramble)),
              ),
            )
            frames.push(Eval(child, w, delegate))
          }
          Combine(Ply(child, count)) => {
            frames.push(
              Apply(
                expr,
                w,
                delegate,
                MapCost(cost => cost.plied(count).layers(1)),
              ),
            )
            frames.push(Eval(child, w, delegate))
          }
          Combine(Degrade(child, _, _)) => {
            frames.push(Apply(expr, w, delegate, Layers(2)))
            frames.push(Eval(child, w, delegate))
          }
          Combine(Euclid(child, rhythm)) =>
            if rhythm.is_silent() {
              finish(expr, w, delegate, @pattern.CostShares::empty())
            } else {
              frames.push(
                Apply(expr, w, delegate, MapCost(cost => cost.euclid(rhythm))),
              )
              frames.push(Eval(child, w, delegate))
            }
          Combine(Every(base, changed, _)) => {
            let shift_changed = memo[base].has_buses() &&
              memo[changed].has_buses()
            frames.push(Apply(expr, w, delegate, EveryMax(shift_changed)))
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
                  Apply(
                    expr,
                    w,
                    delegate,
                    MapCost(cost => transform(idx, cost)),
                  ),
                )
                frames.push(Eval(children[idx], w, delegate))
              }
              None => finish(expr, w, delegate, @pattern.CostShares::empty())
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
                  Apply(
                    expr,
                    w,
                    delegate,
                    MapCost(cost => transform(idx, cost)),
                  ),
                )
                frames.push(Eval(children[idx], w, delegate))
              }
              None => finish(expr, w, delegate, @pattern.CostShares::empty())
            }
          }
          Combine(Stack([only])) => {
            frames.push(Apply(expr, w, delegate, Identity))
            frames.push(Eval(only, w, delegate))
          }
          Combine(Stack(children)) => {
            let shifts = expr_shift_flags(children[:], memo)
            match metric {
              Events | Work => {
                frames.push(
                  Apply(expr, w, delegate, StackSum(children, shifts)),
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
                        w,
                        delegate,
                        StackMax(idx, children[idx], shifts[idx]),
                      ),
                    )
                    frames.push(Eval(children[idx], w, delegate))
                  }
                  None =>
                    finish(expr, w, delegate, @pattern.CostShares::empty())
                }
            }
          }
        }
      }
      Apply(expr, w, delegate, op) => {
        let raw = match op {
          Identity => results.unsafe_pop()
          Layers(n) => results.unsafe_pop().layers(n)
          MapCost(f) => results.unsafe_pop().map_costs(f)
          RefDelegate(site, label, target) => {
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
          StackSum(children, shifts) => {
            let count = children.length()
            let base = results.length() - count
            let combined : Array[
              (@pattern.CostCulprit[PatternExpr], @pattern.NodeCost),
            ] = []
            for i in 0..<count {
              let branch = stack_branch_shares(
                expr,
                i,
                children[i],
                results[base + i],
                w,
              )
              for item in branch.entries() {
                combined.push((item.0, item.1.shifted_if(shifts[i])))
              }
            }
            results.truncate(base)
            @pattern.CostShares::merge(combined).layers(2)
          }
          StackMax(idx, child, shift) =>
            stack_branch_shares(expr, idx, child, results.unsafe_pop(), w).map_costs(cost => {
                cost.shifted_if(shift).layers(2)
              },
            )
        }
        finish(expr, w, delegate, raw)
      }
    }
  }
  results.unsafe_pop().evaluate(metric, width, from_cycle_start)
}
