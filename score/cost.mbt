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
    Turns({ parts, lap, .. }) => NodeCost::in_turn(parts.iter().collect(), lap)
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
    Turns({ parts, lap, .. }) =>
      SignalCost::slots(parts.iter().collect(), WholeTurns(lap~))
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
fn[T] retrigger_structure_cost(selector : PatternTree[T]) -> NodeCost {
  atom_tree_node_cost(selector).layers(1)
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
      Retrigger(base, Slice(indices, _)) =>
        eval(base).retriggered_by(retrigger_structure_cost(indices))
      Retrigger(base, Struct(rhythm)) =>
        eval(base).retriggered_by(retrigger_structure_cost(rhythm))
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
      Control(child, _, _) | Retrigger(child, _) | Instruments(child, _) => {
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
/// What a unary `PatternExpr` wrapper makes of the cost of its child.
fn unary_wrapper_cost(expr : PatternExpr) -> (NodeCost) -> NodeCost {
  match expr.kind {
    Control(_, control, values) => {
      let signal = control_tree_signal_cost(values, control)
      cost => cost.merged_control(signal)
    }
    Instruments(_, voices) =>
      if is_single_leaf_tree(voices) {
        cost => cost.layers(1)
      } else {
        let provider = atom_tree_node_cost(voices).layers(2)
        cost => cost.merged_at_onset(provider)
      }
    Retrigger(_, Slice(indices, _)) => {
      let structure = retrigger_structure_cost(indices)
      cost => cost.retriggered_by(structure)
    }
    Retrigger(_, Struct(rhythm)) => {
      let structure = retrigger_structure_cost(rhythm)
      cost => cost.retriggered_by(structure)
    }
    Combine(
      Fast(_, _)
      | Slow(_, _)
      | Reverse(_)
      | Shift(_, _)
      | Iter(_, _)
      | LoopCycle(_, _)
      | Scramble(_, _) as structure,
    ) => {
      let geom = unary_time_geom(structure)
      cost => cost.map_time_opt(geom)
    }
    Combine(Ply(_, count)) => cost => cost.plied(count).layers(1)
    Combine(Degrade(_, _, _)) => cost => cost.layers(2)
    Reference(_, _, label=None) => cost => cost.layers(1)
    Combine(Euclid(_, rhythm)) => cost => cost.euclid(rhythm)
    _ => cost => cost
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
/// Post-order continuation for `PatternExpr::cost_shares`.
priv enum CostShareOp {
  Identity
  WrapUnary((NodeCost) -> NodeCost)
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
  /// `width` is how many cycles of `expr` the query reads there.
  Eval(expr~ : PatternExpr, delegate~ : Bool, width~ : Double)
  Apply(key~ : CostShareKey, op~ : CostShareOp)
}

///|
/// The mode and the width step in which an expression has its shares.
#derive(Eq, Hash)
priv struct CostShareKey {
  expr : PatternExpr
  delegate : Bool
  width_step : Int32
}

///|
/// Widths in one octave that are told apart where a shared expression is read at
/// several. The paths to it can have more widths than there is time for.
const WIDTH_STEPS : Double = 2.0

///|
/// Past this many octaves from one cycle all widths are one step: either what grows with the
/// width decides there, or what does not.
const WIDTH_OCTAVES : Double = 24.0

///|
fn width_step(width : Double) -> Int32 {
  if width > 0.0 {
    let octave = @math.log2(width).clamp(min=-WIDTH_OCTAVES, max=WIDTH_OCTAVES)
    (octave * WIDTH_STEPS).floor().to_int()
  } else {
    (-WIDTH_OCTAVES * WIDTH_STEPS).to_int()
  }
}

///|
/// Finite, so that a cost that does not grow with the width stays a number.
const MAX_WIDTH : Double = 1.0e300

///|
/// The width at which a child of cost `child` spends in the proportion in which `wrap` makes
/// it spend at `width`: what grows with the width, against what does not. `wrap` is the cost
/// of the parent, so no transform has a rule of its own here.
fn width_in_child(
  metric : QueryCostMetric,
  width : Double,
  child : NodeCost,
  wrap : (NodeCost) -> NodeCost,
) -> Double {
  let bound = (cost : NodeCost) => {
    if metric is Events {
      cost.events
    } else {
      cost.work
    }
  }
  let { q, d, anywhere, .. } = bound(child)
  let nothing = WidthBound::constant(0.0)
  let spent = (part : (WidthBound) -> WidthBound) => {
    let cost = { ..child, events: part(child.events), work: part(child.work), }
    bound(wrap(cost)).at(width, false)
  }
  let least = spent(_ => nothing)
  let growing = spent(b => { ..nothing, q: b.q, d: b.d, }) - least
  let fixed = spent(b => { ..b, q: 0.0, d: 0.0, }) - least
  // The width where `q·w² + d·w` is to `anywhere` as `growing` is to `fixed`.
  let grown = growing / fixed * anywhere
  guard !grown.is_inf() else { return MAX_WIDTH }
  let half = d / 2.0
  let inner = grown / (half + @math.hypot(half, q.sqrt() * grown.sqrt()))
  // It is not a number for a child that costs nothing.
  if inner >= 0.0 {
    inner.min(MAX_WIDTH)
  } else {
    width
  }
}

///|
/// Attribute `metric` at query width `width` across named `Reference` nodes and
/// unnamed `Stack` branches in this `PatternExpr`.
///
/// A sequence blames its heaviest slot at the width at which it is read. Shares are
/// memoized by expression, mode and `width_step`, and evaluated at `width` once at the
/// root. Widths within one step share the slot of the first, so what is read at both
/// may blame a slot that is a little lighter than another.
#internal(score_compilation)
pub fn PatternExpr::cost_shares(
  self : PatternExpr,
  metric : QueryCostMetric,
  width : Double,
  from_cycle_start~ : Bool = false,
  anchors? : SourceAnchors,
) -> ReadOnlyArray[(CostCulprit, Double)] {
  let memo = expr_node_cost_table(self, anchors)
  let share_memo : Map[CostShareKey, CostShares] = Map([])
  let frames : Array[CostShareFrame] = [Eval(expr=self, delegate=true, width~)]
  let results : Array[CostShares] = []
  let static_metric : ((NodeCost) -> Double)? = match metric {
    Depth => Some(cost => cost.depth.to_double())
    Magnitude => Some(cost => cost.magnitude.bound())
    Events | Work => None
  }
  // Shares depend on the width only where a slot is chosen. Depth and size are the same at
  // every width.
  let by_width : Map[PatternExpr, Bool] = self.fold_table((expr, eval) => {
    match expr.kind {
      Combine(Sequence(_) | Weighted(_) | Turns(_)) => static_metric is None
      // Without delegation it takes the whole cost of its target.
      Reference(_, target, label=Some(_)) =>
        target.is_delegatable_wrapper() && eval(target)
      _ => {
        let mut any = false
        expr.each_child(child => any = any || eval(child))
        any
      }
    }
  })
  fn eval_in(
    child : PatternExpr,
    delegate : Bool,
    width : Double,
    wrap : (NodeCost) -> NodeCost,
  ) -> CostShareFrame {
    let width = if by_width[child] {
      width_in_child(metric, width, memo[child], wrap)
    } else {
      width
    }
    Eval(expr=child, delegate~, width~)
  }

  fn finish(key : CostShareKey, raw : CostShares) -> Unit {
    let has_frame = anchors.bind(a => a.frame_for(key.expr)) is Some(_)
    let result = if has_frame { raw.layers(1) } else { raw }
    share_memo[key] = result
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
      Eval(expr~, delegate~, width~) => {
        let width_step = if by_width[expr] { width_step(width) } else { 0 }
        let key = CostShareKey::{ expr, delegate, width_step, }
        if share_memo.get(key) is Some(cached) {
          results.push(cached)
          continue
        }
        match expr.kind {
          Play(_) | Chord(_, _) | Combine(Silence) =>
            finish(key, CostShares::empty())
          Reference(site, target, label=Some(_) as label) =>
            if delegate && target.is_delegatable_wrapper() {
              frames.push(Apply(key~, op=RefDelegate(site~, label~, target~)))
              frames.push(Eval(expr=target, delegate=true, width~))
            } else {
              let ref_cost = memo[target].layers(1)
              let resolved = if ref_cost.is_nonzero_for(metric) {
                CostShares::single(Reference(site, label~), ref_cost)
              } else {
                CostShares::empty()
              }
              finish(key, resolved)
            }
          // An author cannot find what has no name, only what is in it.
          Reference(_, child, label=None)
          | Control(child, _, _)
          | Instruments(child, _)
          | Retrigger(child, _)
          | Combine(
            Reverse(child)
            | Iter(child, _)
            | LoopCycle(child, _)
            | Scramble(child, _)
            | Ply(child, _)
            | Degrade(child, _, _),
          ) => {
            let wrap = unary_wrapper_cost(expr)
            frames.push(Apply(key~, op=WrapUnary(wrap)))
            frames.push(eval_in(child, delegate, width, wrap))
          }
          Combine(Fast(child, _) | Slow(child, _)) => {
            let wrap = unary_wrapper_cost(expr)
            frames.push(Apply(key~, op=WrapUnary(wrap)))
            frames.push(eval_in(child, false, width, wrap))
          }
          Combine(Shift(child, delta)) => {
            let wrap = unary_wrapper_cost(expr)
            frames.push(Apply(key~, op=WrapUnary(wrap)))
            frames.push(
              eval_in(child, delegate && delta.is_integer(), width, wrap),
            )
          }
          Combine(Euclid(child, rhythm)) =>
            if rhythm.is_silent() {
              finish(key, CostShares::empty())
            } else {
              let wrap = unary_wrapper_cost(expr)
              frames.push(Apply(key~, op=WrapUnary(wrap)))
              frames.push(eval_in(child, delegate, width, wrap))
            }
          Jux(base, changed) => {
            let branches = jux_branch_costs(memo[base], memo[changed])
            match static_metric {
              None => {
                frames.push(
                  Apply(key~, op=JuxSum(shift_changed=branches.shift_changed)),
                )
                frames.push(Eval(expr=changed, delegate~, width~))
                frames.push(Eval(expr=base, delegate~, width~))
              }
              Some(score) =>
                if score(branches.changed) > score(branches.base) {
                  frames.push(
                    Apply(key~, op=JuxBranch(shift=branches.shift_changed)),
                  )
                  frames.push(Eval(expr=changed, delegate~, width~))
                } else {
                  frames.push(Apply(key~, op=JuxBranch(shift=false)))
                  frames.push(Eval(expr=base, delegate~, width~))
                }
            }
          }
          Combine(Every(base, changed, _)) => {
            let shift_changed = memo[base].has_buses && memo[changed].has_buses
            let wrap = NodeCost::per_cycle
            frames.push(Apply(key~, op=EveryMax(shift_changed~)))
            frames.push(eval_in(changed, delegate, width, wrap))
            frames.push(eval_in(base, delegate, width, wrap))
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
                    key~,
                    op=Slot(total_weight~, weight=1.0, shift=shifts[idx]),
                  ),
                )
                let wrap = cost => NodeCost::slot(total_weight, 1.0, cost)
                frames.push(eval_in(children[idx], delegate, width, wrap))
              }
              None => finish(key, CostShares::empty())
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
                    key~,
                    op=Slot(
                      total_weight~,
                      weight=weights[idx].to_double(),
                      shift=shifts[idx],
                    ),
                  ),
                )
                let weight = weights[idx].to_double()
                let wrap = cost => NodeCost::slot(total_weight, weight, cost)
                frames.push(eval_in(children[idx], delegate, width, wrap))
              }
              None => finish(key, CostShares::empty())
            }
          }
          Combine(Turns({ parts, lap, .. })) => {
            let shifts = expr_shift_flags(parts[:], memo)
            match
              heaviest_index(parts.length(), i => {
                memo
                .get(parts[i])
                .map(cost => {
                  NodeCost::in_turn([cost.shifted_if(shifts[i])], lap).metric_value(
                    metric, width, from_cycle_start,
                  )
                })
              }) {
              Some(idx) => {
                let wrap = (cost : NodeCost) => NodeCost::in_turn([cost], lap)
                frames.push(
                  Apply(
                    key~,
                    op=WrapUnary(cost => wrap(cost.shifted_if(shifts[idx]))),
                  ),
                )
                frames.push(eval_in(parts[idx], delegate, width, wrap))
              }
              None => finish(key, CostShares::empty())
            }
          }
          Combine(Stack([only])) => {
            frames.push(Apply(key~, op=Identity))
            frames.push(Eval(expr=only, delegate~, width~))
          }
          Combine(Stack(children)) => {
            let shifts = expr_shift_flags(children[:], memo)
            match static_metric {
              None => {
                frames.push(Apply(key~, op=StackSum(children~, shifts~)))
                for i = children.length() - 1; i >= 0; i = i - 1 {
                  frames.push(Eval(expr=children[i], delegate~, width~))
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
                        key~,
                        op=StackMax(
                          index=idx,
                          child=children[idx],
                          shift=shifts[idx],
                        ),
                      ),
                    )
                    frames.push(Eval(expr=children[idx], delegate~, width~))
                  }
                  None => finish(key, CostShares::empty())
                }
            }
          }
        }
      }
      Apply(key~, op~) => {
        let { expr, .. } = key
        let raw = match op {
          Identity => results.unsafe_pop()
          WrapUnary(wrap) => results.unsafe_pop().map_costs(wrap)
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
        finish(key, raw)
      }
    }
  }
  results.unsafe_pop().evaluate(metric, width, from_cycle_start)
}
