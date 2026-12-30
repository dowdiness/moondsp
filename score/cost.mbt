///|
/// Direct O(V + E) query-cost and culprit-attribution analysis over `PatternExpr`
/// DAGs, using the local `NodeCost` / `SignalCost` algebra in `cost_algebra.mbt`
/// and `CostShares` in `cost_shares.mbt`.

///|
fn structure_node_cost(structure : PatternStructure[NodeCost]) -> NodeCost {
  match structure {
    Silence => NodeCost::silent()
    Sequence(items) => NodeCost::sequenced(items.iter().collect())
    Stack([only]) => only
    Stack(items) =>
      NodeCost::stacked(shift_sibling_costs(items.iter().collect())).layers(2)
    Weighted(slots) => NodeCost::weighted(slots.members(), slots.weights())
    Reverse(child)
    | Fast(child, _)
    | Slow(child, _)
    | Shift(child, _)
    | Iter(child, _)
    | LoopCycle(child, _)
    | Scramble(child, _) => child.map_time_opt(unary_time_geom(structure))
    Ply(child, count) => child.plied(count).layers(1)
    Euclid(child, rhythm) => child.euclid(rhythm)
    Degrade(child, _, _) => child.layers(2)
    Every(base, changed, _) => {
      let branches = every_branch_costs(base, changed)
      (branches.base | branches.changed).per_cycle().layers(1)
    }
  }
}

///|
fn structure_signal_cost(
  structure : PatternStructure[SignalCost],
) -> SignalCost {
  match structure {
    Silence => SignalCost::leaf()
    Sequence(items) =>
      SignalCost::slots(
        items.iter().collect(),
        UniformSlots(count=items.length()),
      )
    Stack([only]) => only
    Stack(items) => SignalCost::stacked(items.iter().collect())
    Weighted(slots) =>
      SignalCost::slots(slots.members(), WeightedSlots(weights=slots.weights()))
    Reverse(child)
    | Fast(child, _)
    | Slow(child, _)
    | Shift(child, _)
    | Iter(child, _)
    | LoopCycle(child, _)
    | Scramble(child, _) => child.map_time_opt(unary_time_geom(structure))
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
) -> SignalCost {
  let key_count = control.keys().length()
  tree.fold(combine=structure_signal_cost, leaf=input => {
    match input {
      Value(_) => SignalCost::leaf()
      Signal(_, low=_, high=_, rate~) => {
        let base = if key_count <= 1 {
          SignalCost::leaf()
        } else {
          SignalCost::stacked(Array::make(key_count, SignalCost::leaf()))
        }
        if rate == @pattern.TimeScale::unit() {
          base
        } else {
          base.map_time(TimeGeom::for_scale(rate))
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
fn[A] atom_tree_node_cost(tree : PatternTree[A]) -> NodeCost {
  tree.fold(combine=structure_node_cost, leaf=_ => NodeCost::pure().layers(1))
}

///|
fn expr_node_cost_table(
  root : PatternExpr,
  anchors : SourceAnchors?,
  table? : Map[PatternExpr, NodeCost],
) -> Map[PatternExpr, NodeCost] {
  root.fold_table(table?, (expr, eval) => {
    let raw = match expr.kind {
      Play(_) => NodeCost::pure().layers(1)
      Chord(_, notes) =>
        NodeCost::stacked(
          Array::make(notes.length(), NodeCost::pure().layers(1)),
        ).layers(2)
      Reference(_, target, ..) => eval(target).layers(1)
      Combine(structure) => structure_node_cost(structure.map(eval))
      Jux(base, changed) => {
        let branches = jux_branch_costs(eval(base), eval(changed))
        (branches.base + branches.changed).layers(2)
      }
      Instruments(base, voices) =>
        if is_single_leaf_tree(voices) {
          eval(base).layers(1)
        } else {
          eval(base).merged_at_onset(atom_tree_node_cost(voices).layers(2))
        }
      Slice(base, indices, _) =>
        eval(base).retriggered_by(atom_tree_node_cost(indices).layers(1))
      Control(base, control, values) =>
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
      Control(child, _, _) | Slice(child, _, _) | Instruments(child, _) => {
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
  memo : Map[PatternExpr, NodeCost],
) -> Array[Bool] {
  let mut earlier_buses = false
  let flags : Array[Bool] = []
  for child in children {
    let has_buses = match memo.get(child) {
      Some(cost) => cost.has_buses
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
/// Apply a unary `PatternExpr` wrapper's cost transformation to `shares`.
fn apply_unary_share_wrapper(
  expr : PatternExpr,
  shares : CostShares,
) -> CostShares {
  match expr.kind {
    Control(_, control, values) => {
      let signal = control_tree_signal_cost(values, control)
      shares.map_costs(cost => cost.merged_control(signal))
    }
    Instruments(_, voices) =>
      if is_single_leaf_tree(voices) {
        shares.layers(1)
      } else {
        let provider = atom_tree_node_cost(voices).layers(2)
        shares.map_costs(cost => cost.merged_at_onset(provider))
      }
    Slice(_, indices, _) => {
      let structure = atom_tree_node_cost(indices).layers(1)
      shares.map_costs(cost => cost.retriggered_by(structure))
    }
    Combine(
      Fast(_, _)
      | Slow(_, _)
      | Reverse(_)
      | Shift(_, _)
      | Iter(_, _)
      | LoopCycle(_, _)
      | Scramble(_, _) as structure,
    ) =>
      match unary_time_geom(structure) {
        Some(geom) => shares.map_costs(cost => cost.map_time(geom))
        None => shares
      }
    Combine(Ply(_, count)) =>
      shares.map_costs(cost => cost.plied(count).layers(1))
    Combine(Degrade(_, _, _)) => shares.layers(2)
    Reference(_, _, label=None) => shares.layers(1)
    Combine(Euclid(_, rhythm)) => shares.map_costs(cost => cost.euclid(rhythm))
    _ => shares
  }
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
) -> QueryCost {
  expr_node_cost_table(self, anchors)[self].to_query_cost(
    width,
    from_cycle_start~,
  )
}

///|
/// What queries of many expressions of one score cost. Expressions that share a
/// part count it once.
#internal(score_compilation)
struct QueryCosts {
  anchors : SourceAnchors?
  table : Map[PatternExpr, NodeCost]
}

///|
pub fn QueryCosts::QueryCosts(anchors? : SourceAnchors) -> QueryCosts {
  { anchors, table: Map([]), }
}

///|
/// `PatternExpr::query_cost` of `expr`.
pub fn QueryCosts::of(
  self : QueryCosts,
  expr : PatternExpr,
  width : Double,
) -> QueryCost {
  let { anchors, table, } = self
  expr_node_cost_table(expr, anchors, table~)[expr].to_query_cost(width)
}

///|
/// Whether `cost` can be non-zero for `metric` at any query width.
fn NodeCost::is_nonzero_for(self : NodeCost, metric : QueryCostMetric) -> Bool {
  match metric {
    Events => self.events.anywhere > 0.0
    Work | Depth | Magnitude => true
  }
}

///|
/// Post-order continuation for `PatternExpr::cost_shares`. Unary wrappers read
/// their parameters directly from `expr.kind` in `WrapUnary` instead of
/// duplicating every AST constructor into `CostShareOp`.
priv enum CostShareOp {
  Identity
  WrapUnary
  Slot(total_weight~ : Double, weight~ : Double, shift~ : Bool)
  JuxBranch(shift~ : Bool)
  RefDelegate(
    site~ : @identity.PatternNodeId,
    label~ : String?,
    target~ : PatternExpr,
  )
  JuxSum(shift_changed~ : Bool)
  EveryMax(shift_changed~ : Bool)
  StackSum(children~ : ReadOnlyArray[PatternExpr], shifts~ : Array[Bool])
  StackMax(index~ : Int32, child~ : PatternExpr, shift~ : Bool)
}

///|
priv enum CostShareFrame {
  Eval(expr~ : PatternExpr, delegate~ : Bool)
  Apply(expr~ : PatternExpr, delegate~ : Bool, op~ : CostShareOp)
}

///|
/// Attribute `metric` at query width `width` across named `Reference` nodes and
/// unnamed `Stack` branches in this `PatternExpr`.
///
/// Shares are memoized by `(expr, delegate)` without local query width — so
/// every DAG node is visited at most twice even under distinct `Fast`/`Slow`
/// factors — and evaluated at `width` once at the root.
#internal(score_compilation)
pub fn PatternExpr::cost_shares(
  self : PatternExpr,
  metric : QueryCostMetric,
  width : Double,
  from_cycle_start~ : Bool = false,
  anchors? : SourceAnchors,
) -> ReadOnlyArray[(CostCulprit, Double)] {
  let memo = expr_node_cost_table(self, anchors)
  let share_memo : Map[(PatternExpr, Bool), CostShares] = Map([])
  let frames : Array[CostShareFrame] = [Eval(expr=self, delegate=true)]
  let results : Array[CostShares] = []
  let static_metric : ((NodeCost) -> Double)? = match metric {
    Depth => Some(cost => cost.depth.to_double())
    Magnitude => Some(cost => cost.magnitude.bound())
    Events | Work => None
  }
  fn finish(expr : PatternExpr, delegate : Bool, raw : CostShares) -> Unit {
    let has_frame = anchors.bind(a => a.frame_for(expr)) is Some(_)
    let result = if has_frame { raw.layers(1) } else { raw }
    share_memo[(expr, delegate)] = result
    results.push(result)
  }
  fn stack_branch_shares(
    stack_expr : PatternExpr,
    idx : Int32,
    child : PatternExpr,
    child_shares : CostShares,
  ) -> CostShares {
    let culprit = CostCulprit::StackBranch(stack_expr, idx + 1)
    if child_shares.has_named_reference() {
      child_shares.reattribute_anonymous(culprit)
    } else if memo.get(child) is Some(cost) && cost.is_nonzero_for(metric) {
      CostShares::single(culprit, cost)
    } else {
      CostShares::empty()
    }
  }
  while frames.pop() is Some(frame) {
    match frame {
      Eval(expr~, delegate~) => {
        if share_memo.get((expr, delegate)) is Some(cached) {
          results.push(cached)
          continue
        }
        match expr.kind {
          Play(_) | Chord(_, _) | Combine(Silence) =>
            finish(expr, delegate, CostShares::empty())
          Reference(site, target, label=Some(_) as label) =>
            if delegate && target.is_delegatable_wrapper() {
              frames.push(
                Apply(expr~, delegate~, op=RefDelegate(site~, label~, target~)),
              )
              frames.push(Eval(expr=target, delegate=true))
            } else {
              let ref_cost = memo[target].layers(1)
              let resolved = if ref_cost.is_nonzero_for(metric) {
                CostShares::single(Reference(site, label~), ref_cost)
              } else {
                CostShares::empty()
              }
              finish(expr, delegate, resolved)
            }
          // An author cannot find what has no name, only what is in it.
          Reference(_, child, label=None)
          | Control(child, _, _)
          | Instruments(child, _)
          | Slice(child, _, _)
          | Combine(
            Reverse(child)
            | Iter(child, _)
            | LoopCycle(child, _)
            | Scramble(child, _)
            | Ply(child, _)
            | Degrade(child, _, _),
          ) => {
            frames.push(Apply(expr~, delegate~, op=WrapUnary))
            frames.push(Eval(expr=child, delegate~))
          }
          Combine(Fast(child, _) | Slow(child, _)) => {
            frames.push(Apply(expr~, delegate~, op=WrapUnary))
            frames.push(Eval(expr=child, delegate=false))
          }
          Combine(Shift(child, delta)) => {
            frames.push(Apply(expr~, delegate~, op=WrapUnary))
            frames.push(
              Eval(expr=child, delegate=delegate && delta.is_integer()),
            )
          }
          Combine(Euclid(child, rhythm)) =>
            if rhythm.is_silent() {
              finish(expr, delegate, CostShares::empty())
            } else {
              frames.push(Apply(expr~, delegate~, op=WrapUnary))
              frames.push(Eval(expr=child, delegate~))
            }
          Jux(base, changed) => {
            let branches = jux_branch_costs(memo[base], memo[changed])
            match static_metric {
              None => {
                frames.push(
                  Apply(
                    expr~,
                    delegate~,
                    op=JuxSum(shift_changed=branches.shift_changed),
                  ),
                )
                frames.push(Eval(expr=changed, delegate~))
                frames.push(Eval(expr=base, delegate~))
              }
              Some(score) =>
                if score(branches.changed) > score(branches.base) {
                  frames.push(
                    Apply(
                      expr~,
                      delegate~,
                      op=JuxBranch(shift=branches.shift_changed),
                    ),
                  )
                  frames.push(Eval(expr=changed, delegate~))
                } else {
                  frames.push(
                    Apply(expr~, delegate~, op=JuxBranch(shift=false)),
                  )
                  frames.push(Eval(expr=base, delegate~))
                }
            }
          }
          Combine(Every(base, changed, _)) => {
            let shift_changed = memo[base].has_buses && memo[changed].has_buses
            frames.push(Apply(expr~, delegate~, op=EveryMax(shift_changed~)))
            frames.push(Eval(expr=changed, delegate~))
            frames.push(Eval(expr=base, delegate~))
          }
          Combine(Sequence(children)) => {
            let count = children.length()
            let total_weight = count.to_double()
            let shifts = expr_shift_flags(children[:], memo)
            match
              heaviest_index(count, i => {
                memo
                .get(children[i])
                .map(cost => {
                  NodeCost::slot(total_weight, 1.0, cost.shifted_if(shifts[i])).metric_value(
                    metric, width, from_cycle_start,
                  )
                })
              }) {
              Some(idx) => {
                frames.push(
                  Apply(
                    expr~,
                    delegate~,
                    op=Slot(total_weight~, weight=1.0, shift=shifts[idx]),
                  ),
                )
                frames.push(Eval(expr=children[idx], delegate~))
              }
              None => finish(expr, delegate, CostShares::empty())
            }
          }
          Combine(Weighted(slots)) => {
            let children = slots.members()
            let weights = slots.weights()
            let total_weight = sum_weights(weights)
            let shifts = expr_shift_flags(children[:], memo)
            match
              heaviest_index(children.length(), i => {
                memo
                .get(children[i])
                .map(cost => {
                  NodeCost::slot(
                    total_weight,
                    weights[i].to_double(),
                    cost.shifted_if(shifts[i]),
                  ).metric_value(metric, width, from_cycle_start)
                })
              }) {
              Some(idx) => {
                frames.push(
                  Apply(
                    expr~,
                    delegate~,
                    op=Slot(
                      total_weight~,
                      weight=weights[idx].to_double(),
                      shift=shifts[idx],
                    ),
                  ),
                )
                frames.push(Eval(expr=children[idx], delegate~))
              }
              None => finish(expr, delegate, CostShares::empty())
            }
          }
          Combine(Stack([only])) => {
            frames.push(Apply(expr~, delegate~, op=Identity))
            frames.push(Eval(expr=only, delegate~))
          }
          Combine(Stack(children)) => {
            let shifts = expr_shift_flags(children[:], memo)
            match static_metric {
              None => {
                frames.push(
                  Apply(expr~, delegate~, op=StackSum(children~, shifts~)),
                )
                for i = children.length() - 1; i >= 0; i = i - 1 {
                  frames.push(Eval(expr=children[i], delegate~))
                }
              }
              Some(score) =>
                match
                  heaviest_index(children.length(), i => {
                    memo
                    .get(children[i])
                    .map(cost => score(cost.shifted_if(shifts[i])))
                  }) {
                  Some(idx) => {
                    frames.push(
                      Apply(
                        expr~,
                        delegate~,
                        op=StackMax(
                          index=idx,
                          child=children[idx],
                          shift=shifts[idx],
                        ),
                      ),
                    )
                    frames.push(Eval(expr=children[idx], delegate~))
                  }
                  None => finish(expr, delegate, CostShares::empty())
                }
            }
          }
        }
      }
      Apply(expr~, delegate~, op~) => {
        let raw = match op {
          Identity => results.unsafe_pop()
          WrapUnary => apply_unary_share_wrapper(expr, results.unsafe_pop())
          Slot(total_weight~, weight~, shift~) =>
            results
            .unsafe_pop()
            .map_costs(cost => {
              NodeCost::slot(total_weight, weight, cost.shifted_if(shift))
            })
          JuxBranch(shift~) => {
            let pan = NodeCost::pure()
            results
            .unsafe_pop()
            .map_costs(cost => cost.shifted_if(shift).merged_with(pan).layers(2))
          }
          RefDelegate(site~, label~, target~) => {
            let inner = results.unsafe_pop()
            if inner.has_named_reference() {
              inner.reattribute_anonymous(Reference(site, label~)).layers(1)
            } else {
              let ref_cost = memo[target].layers(1)
              if ref_cost.is_nonzero_for(metric) {
                CostShares::single(Reference(site, label~), ref_cost)
              } else {
                CostShares::empty()
              }
            }
          }
          JuxSum(shift_changed~) => {
            let pan = NodeCost::pure()
            let changed_shares = results.unsafe_pop()
            let base_shares = results.unsafe_pop()
            let combined : Array[(CostCulprit, NodeCost)] = []
            for item in base_shares.entries {
              combined.push((item.0, item.1.merged_with(pan)))
            }
            for item in changed_shares.entries {
              combined.push(
                (item.0, item.1.shifted_if(shift_changed).merged_with(pan)),
              )
            }
            CostShares::merge(combined).layers(2)
          }
          EveryMax(shift_changed~) => {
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
          StackSum(children~, shifts~) => {
            let count = children.length()
            let base = results.length() - count
            let combined : Array[(CostCulprit, NodeCost)] = []
            for i in 0..<count {
              let branch = stack_branch_shares(
                expr,
                i,
                children[i],
                results[base + i],
              )
              for item in branch.entries {
                combined.push((item.0, item.1.shifted_if(shifts[i])))
              }
            }
            results.truncate(base)
            CostShares::merge(combined).layers(2)
          }
          StackMax(index~, child~, shift~) =>
            stack_branch_shares(expr, index, child, results.unsafe_pop()).map_costs(cost => {
                cost.shifted_if(shift).layers(2)
              },
            )
        }
        finish(expr, delegate, raw)
      }
    }
  }
  results.unsafe_pop().evaluate(metric, width, from_cycle_start)
}
