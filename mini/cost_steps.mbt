///|
/// A step on the way from a literal to the whole score, and what the score would
/// spend of a budget if it ended there.
#derive(Eq, Debug)
pub struct CostStep {
  /// Parts that sound together are written in no one place.
  position : TextPosition?
  /// The start of its code, or how many sound together there.
  code : String
  usage : BudgetUsage
}

///|
/// A step that changes the count by less than this factor is left out.
const STEP_FACTOR : Double = 1.5

///|
/// What to count for the steps of a budget. Nesting grows by one with each call,
/// so its steps would say nothing.
fn step_metric(budget : PlaybackBudget) -> @score.QueryCostMetric? {
  match query_metric_for_budget(budget) {
    Some(Depth) => None
    metric => metric
  }
}

///|
/// The most steps to show. A long way is shown by its larger changes.
const MAX_COST_STEPS : Int32 = 10

///|
/// How many times over a step changes the count.
fn CostStep::factor(self : CostStep, before : CostStep) -> Double {
  match (before.usage, self.usage) {
    (Overflow, Overflow) => 1.0
    (Measured(_), Overflow) => 1.0 / 0.0
    (Overflow, Measured(_)) => 0.0
    (Measured(before), Measured(after)) =>
      if before == after {
        1.0
      } else {
        after / before
      }
  }
}

///|
/// Leave out the steps that leave the count about as it was. One that lowers it,
/// such as `.slow`, is as much a part of the way as one that raises it. The way
/// ends at the `whole`.
fn telling_steps(
  steps : Array[CostStep],
  whole : BudgetUsage,
) -> Array[CostStep] {
  guard steps.last() is Some(last) else { return [] }
  let mut least = STEP_FACTOR
  let mut kept = []
  while true {
    kept = [steps[0]]
    for step in steps[1:] {
      let factor = step.factor(kept[kept.length() - 1])
      if factor >= least || factor <= 1.0 / least {
        kept.push(step)
      }
    }
    if kept.length() < MAX_COST_STEPS {
      break
    }
    least *= STEP_FACTOR
  }
  if kept[kept.length() - 1].usage.shown() != whole.shown() {
    if kept[kept.length() - 1] == last {
      ignore(kept.pop())
    }
    kept.push({ ..last, usage: whole, })
  }
  kept
}

///|
/// The way through the heaviest branch of each stack, from a literal up to all
/// that `section`, or the pattern, plays, in a query `width` cycles wide.
fn ScoreSources::cost_steps(
  self : ScoreSources,
  budget : PlaybackBudget,
  width : Double,
  costs : @score.QueryCosts,
  section? : String,
) -> Array[CostStep] {
  guard step_metric(budget) is Some(metric) &&
    self is Mini(sources) &&
    sources.roots.get(section) is Some(root) else {
    return []
  }
  let steps : Array[CostStep] = []
  for id = root, call = (None : Int32?) {
    let { span, dot, node, .. } = sources.expressions[id.0]
    let next = match node {
      Reference(_, { body, .. }) => Some(body)
      Stack([first, .. rest], ..) =>
        // The first of equals. The copy of `.off` leads back to what it copies.
        Some(
          rest.fold(init=(first, sources.spent(first, metric, width, costs)), (
            best,
            child,
          ) => {
            let spent = sources.spent(child, metric, width, costs)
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
      let written = sources.harmonies.get(id).unwrap_or(span)
      let start = dot.unwrap_or(written.start)
      let code = match node {
        Stack(branches, ..) if dot is None =>
          "\{branches.length()} patterns together"
        _ => excerpt(sources.text[start:written.end])
      }
      steps.push({
        position: Some(TextPosition(sources.text, start)),
        code,
        usage: BudgetUsage::from_double(sources.spent(id, metric, width, costs)),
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
  budget : PlaybackBudget,
  usage : BudgetUsage,
  width : Double,
  active : ArrayView[Int32],
  anchors? : @score.SourceAnchors,
) -> Array[CostStep] {
  guard step_metric(budget) is Some(metric) && self.sources is Mini(sources) else {
    return []
  }
  let costs = @score.QueryCosts(anchors?)
  guard self.layout is Song(_) else {
    return self.sources.cost_steps(budget, width, costs)
  }
  let mut parts = 0.0
  let mut heaviest : (String, Double)? = None
  for section, copies in section_copies(self.outline, active) {
    guard! sources.roots.get(Some(section)) is Some(id)
    let spent = repeated_cost(copies, sources.spent(id, metric, width, costs))
    if !(heaviest is Some((_, most)) && spent <= most) {
      heaviest = Some((section, spent))
    }
    parts += copies
  }
  guard heaviest is Some((section, _)) else { return [] }
  let steps = self.sources.cost_steps(budget, width, costs, section~)
  if parts > 1.0 {
    let code = "\{format_bound_number(parts)} parts played in one block"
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

///|
/// The step to change: the one that multiplies the count the most, or the
/// literal, if that is over the limit by itself.
fn BudgetUse::steepest(self : BudgetUse) -> CostStep? {
  guard self.steps.get(0) is Some(literal) else { return None }
  if literal.usage.ratio(self.limit) > 1.0 {
    return Some(literal)
  }
  // A step that changes little can only be the last.
  let mut best = (literal, STEP_FACTOR)
  for i in 1..<self.steps.length() {
    let factor = self.steps[i].factor(self.steps[i - 1])
    if factor > best.1 {
      best = (self.steps[i], factor)
    }
  }
  Some(best.0)
}
