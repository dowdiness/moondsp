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
) -> (Map[PatternExpr, @pattern.NodeCost], @pattern.NodeCost) {
  let memo : Map[PatternExpr, @pattern.NodeCost] = Map([])
  letrec eval = (expr : PatternExpr) => {
    if memo.get(expr) is Some(cached) {
      return cached
    }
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
    let cost = raw.shifted_if(has_frame)
    memo[expr] = cost
    cost
  }
  // Children first, so that a long chain of `let`s does not fill the call stack.
  let pending = [(root, false)]
  while pending.pop() is Some((expr, children_done)) {
    if memo.contains(expr) {
      continue
    }
    if children_done {
      ignore(eval(expr))
      continue
    }
    pending.push((expr, true))
    match expr.kind {
      Play(_) | Chord(_, _) => ()
      Combine(structure) =>
        structure.each_child(child => pending.push((child, false)))
      Jux(base, changed) => {
        pending.push((base, false))
        pending.push((changed, false))
      }
      Reference(_, child, ..)
      | Instruments(child, _)
      | Slice(child, _, _)
      | SetControl(child, _, _)
      | ModulateControl(child, _, _) => pending.push((child, false))
    }
  }
  (memo, memo[root])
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
/// Attribute `metric` at query width `width` across named `Reference` nodes and
/// unnamed `Stack` branches in this `PatternExpr`.
#internal(score_compilation)
pub fn PatternExpr::cost_shares(
  self : PatternExpr,
  metric : @pattern.QueryCostMetric,
  width : Double,
  from_cycle_start~ : Bool = false,
  anchors? : SourceAnchors,
) -> ReadOnlyArray[(@pattern.CostCulprit, Double)] {
  let (memo, _) = expr_node_cost_table(self, anchors)
  let share_memo : Map[PatternExpr, @pattern.CostShares] = Map([])
  let stack_ids : Map[PatternExpr, @identity.PatternNodeId] = Map([])
  let mut next_stack_id = 0
  fn stack_node_id(expr : PatternExpr) -> @identity.PatternNodeId {
    stack_ids.get_or_init(expr, () => {
      next_stack_id += 1
      @identity.PatternNodeId::generated(next_stack_id)
    })
  }
  letrec walk = (expr : PatternExpr, w : Double, delegate : Bool) => {
    if delegate && share_memo.get(expr) is Some(cached) {
      return cached
    }
    let raw = match expr.kind {
      Play(_) | Chord(_, _) | Combine(Silence) => @pattern.CostShares::empty()
      Reference(site, target, label~) => {
        let mut resolved = @pattern.CostShares::empty()
        if delegate && target.is_delegatable_wrapper() {
          let inner = walk(target, w, true)
          if inner.has_named_reference() {
            resolved = inner
              .reattribute_anonymous(Reference(site, label~))
              .layers(1)
          }
        }
        if resolved.is_empty() {
          let ref_cost = memo[target].layers(1)
          if ref_cost.metric_value(metric, w, from_cycle_start) > 0.0 {
            resolved = @pattern.CostShares::single(
              Reference(site, label~),
              ref_cost,
            )
          }
        }
        resolved
      }
      SetControl(child, _, _) => {
        let signal = @pattern.SignalCost::leaf()
        walk(child, w, delegate).map_costs(cost => cost.merged_control(signal))
      }
      ModulateControl(child, values, control) => {
        let signal = control_tree_signal_cost(values, control)
        walk(child, w, delegate).map_costs(cost => cost.merged_control(signal))
      }
      Instruments(child, voices) =>
        if is_single_leaf_tree(voices) {
          walk(child, w, delegate).layers(1)
        } else {
          let voice_cost = atom_tree_node_cost(voices).layers(2)
          walk(child, w, delegate).map_costs(cost => {
            cost.merged_at_onset(voice_cost)
          })
        }
      Slice(child, indices, _) => {
        let trigger = atom_tree_node_cost(indices).layers(1)
        walk(child, w, delegate).map_costs(cost => cost.retriggered_by(trigger))
      }
      Jux(base, changed) => {
        let pan = @pattern.NodeCost::pure()
        let (shift_changed, base_panned, changed_panned) = @pattern.jux_branch_costs(
          memo[base],
          memo[changed],
        )
        match metric {
          Events | Work => {
            let combined : Array[(@pattern.CostCulprit, @pattern.NodeCost)] = []
            for item in walk(base, w, delegate).entries() {
              combined.push((item.0, item.1.merged_with(pan)))
            }
            for item in walk(changed, w, delegate).entries() {
              combined.push(
                (item.0, item.1.shifted_if(shift_changed).merged_with(pan)),
              )
            }
            @pattern.CostShares::merge(combined).layers(2)
          }
          Depth | Magnitude =>
            if changed_panned.metric_value(metric, w, from_cycle_start) >
              base_panned.metric_value(metric, w, from_cycle_start) {
              walk(changed, w, delegate).map_costs(cost => {
                cost.shifted_if(shift_changed).merged_with(pan).layers(2)
              })
            } else {
              walk(base, w, delegate).map_costs(cost => {
                cost.merged_with(pan).layers(2)
              })
            }
        }
      }
      Combine(Fast(child, scale)) =>
        walk(child, w * scale.factor().to_double(), false).map_costs(cost => {
          cost.scaled(scale)
        })
      Combine(Slow(child, scale)) =>
        walk(child, w / scale.factor().to_double(), false).map_costs(cost => {
          cost.slowed(scale)
        })
      Combine(Reverse(child)) =>
        walk(child, w, delegate).map_costs(cost => cost.mirrored())
      Combine(Shift(child, delta)) =>
        walk(child, w, delegate && delta.is_integer()).map_costs(cost => {
          cost.shifted(delta)
        })
      Combine(Iter(child, cycles)) =>
        walk(child, w, delegate).map_costs(cost => cost.rotated(cycles))
      Combine(LoopCycle(child, span)) =>
        walk(child, w, delegate).map_costs(cost => cost.looped(span))
      Combine(Scramble(child, scramble)) =>
        walk(child, w, delegate).map_costs(cost => cost.scrambled(scramble))
      Combine(Ply(child, count)) =>
        walk(child, w, delegate).map_costs(cost => cost.plied(count).layers(1))
      Combine(Degrade(child, _, _)) => walk(child, w, delegate).layers(2)
      Combine(Euclid(child, rhythm)) =>
        if rhythm.is_silent() {
          @pattern.CostShares::empty()
        } else {
          walk(child, w, delegate).map_costs(cost => cost.euclid(rhythm))
        }
      Combine(Every(base, changed, _)) => {
        let shift_changed = memo[base].has_buses() && memo[changed].has_buses()
        let base_shares = walk(base, w, delegate).layers(1)
        let changed_shares = walk(changed, w, delegate).map_costs(cost => {
          cost.shifted_if(shift_changed).layers(2)
        })
        base_shares
        .max_of(changed_shares)
        .map_costs(cost => cost.per_cycle().layers(1))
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
          Some(idx) =>
            walk(children[idx], w, delegate).map_costs(cost => {
              transform(idx, cost)
            })
          None => @pattern.CostShares::empty()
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
          Some(idx) =>
            walk(children[idx], w, delegate).map_costs(cost => {
              transform(idx, cost)
            })
          None => @pattern.CostShares::empty()
        }
      }
      Combine(Stack([only])) => walk(only, w, delegate)
      Combine(Stack(children)) => {
        let id = stack_node_id(expr)
        let shifts = expr_shift_flags(children[:], memo)
        fn keep_inner(child_shares : @pattern.CostShares) -> Bool {
          child_shares.has_named_reference() ||
          (children.length() == 1 && !child_shares.is_empty())
        }
        match metric {
          Events | Work => {
            let combined : Array[(@pattern.CostCulprit, @pattern.NodeCost)] = []
            for i, child in children {
              let child_shares = walk(child, w, delegate)
              if keep_inner(child_shares) {
                let normalized = if children.length() > 1 {
                  child_shares.reattribute_anonymous(StackBranch(id, i + 1))
                } else {
                  child_shares
                }
                for item in normalized.entries() {
                  combined.push((item.0, item.1.shifted_if(shifts[i])))
                }
              } else if children.length() > 1 {
                if memo.get(child) is Some(cost) &&
                  cost.metric_value(metric, w, from_cycle_start) > 0.0 {
                  combined.push(
                    (StackBranch(id, i + 1), cost.shifted_if(shifts[i])),
                  )
                }
              }
            }
            @pattern.CostShares::merge(combined).layers(2)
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
                let child_shares = walk(children[idx], w, delegate)
                if keep_inner(child_shares) {
                  let normalized = if children.length() > 1 {
                    child_shares.reattribute_anonymous(StackBranch(id, idx + 1))
                  } else {
                    child_shares
                  }
                  normalized.map_costs(cost => {
                    cost.shifted_if(shifts[idx]).layers(2)
                  })
                } else if children.length() > 1 &&
                  memo.get(children[idx]) is Some(cost) &&
                  cost.metric_value(metric, w, from_cycle_start) > 0.0 {
                  @pattern.CostShares::single(
                    StackBranch(id, idx + 1),
                    cost.shifted_if(shifts[idx]).layers(2),
                  )
                } else {
                  @pattern.CostShares::empty()
                }
              }
              None => @pattern.CostShares::empty()
            }
        }
      }
    }
    let has_frame = anchors.bind(a => a.frame_for(expr)) is Some(_)
    let result = if has_frame { raw.layers(1) } else { raw }
    if delegate {
      share_memo[expr] = result
    }
    result
  }
  walk(self, width, true).evaluate(metric, width, from_cycle_start)
}
