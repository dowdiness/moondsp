///|
/// The dominant contributor to one `QueryCost` dimension of a score:
/// either a referenced definition (by its reference node ID and optional display
/// `label`) or a 1-based member index within an attributable `Stack`, with that
/// stack itself.
#internal(score_compilation)
#derive(Eq, Hash)
pub(all) enum CostCulprit {
  Reference(@identity.PatternNodeId, label~ : String?)
  StackBranch(PatternExpr, Int32)
}

///|
/// What each culprit spends, one entry a culprit.
priv struct CostShares {
  entries : ReadOnlyArray[(CostCulprit, NodeCost)]
}

///|
fn CostShares::empty() -> CostShares {
  { entries: [], }
}

///|
fn CostShares::single(culprit : CostCulprit, cost : NodeCost) -> CostShares {
  { entries: [(culprit, cost)], }
}

///|
fn CostShares::map_costs(
  self : CostShares,
  f : (NodeCost) -> NodeCost,
) -> CostShares {
  {
    entries: ReadOnlyArray::from_array(
      [
        for (culprit, cost) in self.entries => (culprit, f(cost))
      ],
    ),
  }
}

///|
fn CostShares::layers(self : CostShares, count : Int32) -> CostShares {
  self.map_costs(c => c.layers(count))
}

///|
fn CostShares::has_named_reference(self : CostShares) -> Bool {
  self.entries.iter().any(item => item.0 is Reference(_, ..))
}

///|
fn CostShares::merge(entries : Array[(CostCulprit, NodeCost)]) -> CostShares {
  let merged : Map[CostCulprit, NodeCost] = Map([])
  for (culprit, cost) in entries {
    merged.update(culprit, prev => {
      match prev {
        Some(existing) => Some(existing + cost)
        None => Some(cost)
      }
    })
  }
  {
    entries: ReadOnlyArray::from_array(
      [
        for culprit, cost in merged => (culprit, cost)
      ],
    ),
  }
}

///|
fn CostShares::merge_max(
  entries : Array[(CostCulprit, NodeCost)],
) -> CostShares {
  let merged : Map[CostCulprit, NodeCost] = Map([])
  for (culprit, cost) in entries {
    merged.update(culprit, prev => {
      match prev {
        Some(existing) => Some(existing | cost)
        None => Some(cost)
      }
    })
  }
  {
    entries: ReadOnlyArray::from_array(
      [
        for culprit, cost in merged => (culprit, cost)
      ],
    ),
  }
}

///|
fn CostShares::max_of(self : CostShares, other : CostShares) -> CostShares {
  let combined : Array[(CostCulprit, NodeCost)] = [
    ..self.entries,
    ..other.entries,
  ]
  CostShares::merge_max(combined)
}

///|
/// Reattribute anonymous `StackBranch` shares to `parent` while preserving
/// named `Reference` shares, so sibling stacks never collide on branch indices.
fn CostShares::reattribute_anonymous(
  self : CostShares,
  parent : CostCulprit,
) -> CostShares {
  let entries : Array[(CostCulprit, NodeCost)] = [
    for (culprit, cost) in self.entries => {
      match culprit {
        Reference(_, ..) => (culprit, cost)
        StackBranch(_, _) => (parent, cost)
      }
    }
  ]
  CostShares::merge(entries)
}

///|
fn CostShares::evaluate(
  self : CostShares,
  metric : QueryCostMetric,
  width : Double,
  from_cycle_start : Bool,
) -> ReadOnlyArray[(CostCulprit, Double)] {
  let out : Array[(CostCulprit, Double)] = []
  for (culprit, cost) in self.entries {
    // Wrap root cost in `.layers(1)` for the top-level query dispatch layer.
    let value = cost.layers(1).metric_value(metric, width, from_cycle_start)
    if value > 0.0 {
      out.push((culprit, value))
    }
  }
  ReadOnlyArray::from_array(out)
}
