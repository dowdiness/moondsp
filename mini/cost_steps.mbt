///|
/// What to count for the steps of a budget. Nesting grows by one with each call,
/// so its steps would say nothing.
fn step_metric(budget : @song.PlaybackBudget) -> @score.QueryCostMetric? {
  match @song.query_metric_for_budget(budget) {
    Some(Depth) => None
    metric => metric
  }
}

///|
/// The way through the heaviest branch of each stack, from a literal up to all
/// that `section`, or the pattern, plays, in a query `width` cycles wide.
fn MiniSources::cost_steps(
  self : MiniSources,
  budget : @song.PlaybackBudget,
  width : Double,
  costs : @score.QueryCosts,
  section? : String,
) -> Array[@song.CostStep] {
  guard step_metric(budget) is Some(metric) &&
    self.roots.get(section) is Some(root) else {
    return []
  }
  let steps : Array[@song.CostStep] = []
  for id = root, call = (None : Int32?) {
    let { span, dot, node, .. } = self.expressions[id.0]
    let next = match node {
      Reference(_, { body, .. }) => Some(body)
      Stack([first, .. rest], ..) =>
        // The first of equals. The copy of `.off` leads back to what it copies.
        Some(
          rest.fold(init=(first, self.spent(first, metric, width, costs)), (
            best,
            child,
          ) => {
            let spent = self.spent(child, metric, width, costs)
            if spent > best.1 {
              (child, spent)
            } else {
              best
            }
          }).0,
        )
      Apply(child, _) | Instruments(child, _) => Some(child)
      Sounds(_) | Notes(_) | Chords(_) | Silence | Stack([], ..) => None
    }
    let is_step = match dot {
      // Another half of the same call.
      Some(_) => dot != call
      None => !(node is (Reference(_, _) | Stack([_], ..)))
    }
    if is_step {
      let written = self.harmonies.get(id).unwrap_or(span)
      let start = dot.unwrap_or(written.start)
      let code = match node {
        Stack(branches, ..) if dot is None =>
          "\{branches.length()} patterns together"
        _ => excerpt(self.text[start:written.end])
      }
      let pos = TextPosition(self.text, start)
      steps.push({
        position: Some({ at: pos.at, line: pos.line, column: pos.column, }),
        code,
        usage: @song.BudgetUsage::from_double(
          self.spent(id, metric, width, costs),
        ),
      })
    }
    match next {
      Some(next) => continue next, dot
      None => break
    }
  }
  steps.rev_in_place()
  steps
}

///|
/// The steps to all that sounds in a window `width` cycles wide, where each part
/// is `active` so many times and the whole spends `usage`.
fn ScoreInfo::cost_steps(
  self : ScoreInfo,
  budget : @song.PlaybackBudget,
  usage : @song.BudgetUsage,
  width : Double,
  active : ArrayView[Int32],
  anchors? : @score.SourceAnchors,
) -> Array[@song.CostStep] {
  guard step_metric(budget) is Some(metric) else { return [] }
  let costs = @score.QueryCosts(anchors?)
  guard self.layout is Song(_) else {
    return self.sources.cost_steps(budget, width, costs)
  }
  let section_names = ReadOnlyArray::from_array(
    self.outline.map(part => part.section),
  )
  let mut parts = 0.0
  let mut heaviest : (String, Double)? = None
  for section, copies in @song.section_copies(section_names, active) {
    guard! self.sources.roots.get(Some(section)) is Some(id)
    let spent = @song.repeated_cost(
      copies,
      self.sources.spent(id, metric, width, costs),
    )
    if !(heaviest is Some((_, most)) && spent <= most) {
      heaviest = Some((section, spent))
    }
    parts += copies
  }
  guard heaviest is Some((section, _)) else { return [] }
  let steps = self.sources.cost_steps(budget, width, costs, section~)
  if parts > 1.0 {
    let code = "\{@song.format_bound_number(parts)} parts played in one block"
    steps.push({ position: None, code, usage, })
  }
  steps
}

///|
/// What one query of an expression spends, `width` cycles wide.
fn MiniSources::spent(
  self : MiniSources,
  id : ExprId,
  metric : @score.QueryCostMetric,
  width : Double,
  costs : @score.QueryCosts,
) -> Double {
  costs.of(self.nodes[id.0], width).metric(metric)
}
