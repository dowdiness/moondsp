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
/// What `cost` spends of a budget that grows with each call. Nesting only counts
/// the calls, and the other budgets are not counted from the text.
fn stepwise_cost(cost : @score.QueryCost, budget : PlaybackBudget) -> Double? {
  match budget {
    EventsPerBlock => Some(cost.events)
    QueryWork => Some(cost.work)
    TimePrecision => Some(cost.magnitude)
    _ => None
  }
}

///|
/// Leave out the steps that leave the count about as it was. One that lowers it,
/// such as `.slow`, is as much a part of the way as one that raises it.
fn telling_steps(steps : Array[CostStep]) -> Array[CostStep] {
  let kept : Array[CostStep] = []
  for step in steps {
    let tells = match kept.last() {
      None => true
      Some(last) => {
        let (less, more) = if step.usage < last.usage {
          (step.usage, last.usage)
        } else {
          (last.usage, step.usage)
        }
        match (less, more) {
          (Measured(less), Measured(more)) => more >= less * STEP_FACTOR
          (Measured(_), Overflow) => true
          (Overflow, _) => false
        }
      }
    }
    if tells {
      kept.push(step)
    }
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
  section? : String,
  anchors? : @score.SourceAnchors,
) -> Array[CostStep] {
  guard self is Mini(sources) &&
    sources.written_roots.get(section) is Some(root) else {
    return []
  }
  let spent = (id : ExprId) => {
    sources.spent(id, budget, width, anchors?).map(BudgetUsage::from_double)
  }
  let steps : Array[CostStep] = []
  // One call can stand for several expressions, all with its span.
  for id = root, around = (None : MiniSpan?) {
    let { span, node, .. } = sources.expressions[id.0]
    // What it is written after, if anything, and what to follow.
    let (receiver, next) = match node {
      Reference(_, { body, .. }) => (None, Some(body))
      Stack([only], ..) => (None, Some(only))
      Stack([first, second, ..], ..) if !sources.are_apart(first, second) =>
        (Some(first), Some(first))
      Stack([first, .. rest], ..) =>
        (
          None,
          Some(
            rest.fold(init=first, (best, child) => {
              match (spent(child), spent(best)) {
                (Some(a), Some(b)) if a > b => child
                _ => best
              }
            }),
          ),
        )
      Apply(child, _) | Instruments(child, _) => (Some(child), Some(child))
      Sounds(_) | Notes(_) | Chords(_) | Silence | Stack([], ..) => (None, None)
    }
    let is_call = !(node is (Reference(_, _) | Stack([_], ..)))
    if is_call && around != Some(span) {
      guard spent(id) is Some(usage) else { return [] }
      let start = match receiver {
        Some(child) => sources.call_after(child, span)
        None => span.start
      }
      let code = match (receiver, node) {
        (None, Stack(branches, ..)) => "\{branches.length()} patterns together"
        _ => excerpt(sources.text[start:span.end])
      }
      steps.push({
        position: Some(TextPosition(sources.text, start)),
        code,
        usage,
      })
    }
    match next {
      Some(next) => continue next, Some(span)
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
  guard self.sources is Mini(sources) else { return [] }
  guard self.layout is Song(_) else {
    return self.sources.cost_steps(budget, width, anchors?)
  }
  let mut parts = 0.0
  let mut heaviest : (String, Double)? = None
  for section, copies in section_copies(self.outline, active) {
    guard! sources.written_roots.get(Some(section)) is Some(id)
    guard sources.spent(id, budget, width, anchors?) is Some(each) else {
      return []
    }
    let spent = repeated_cost(copies, each)
    if !(heaviest is Some((_, most)) && spent <= most) {
      heaviest = Some((section, spent))
    }
    parts += copies
  }
  guard heaviest is Some((section, _)) else { return [] }
  let steps = self.sources.cost_steps(budget, width, section~, anchors?)
  if parts > 1.0 {
    let code = "\{format_bound_number(parts)} parts together"
    steps.push({ position: None, code, usage, })
  }
  steps
}

///|
/// What one query of an expression spends, `width` cycles wide.
fn MiniSources::spent(
  self : MiniSources,
  id : ExprId,
  budget : PlaybackBudget,
  width : Double,
  anchors? : @score.SourceAnchors,
) -> Double? {
  self.nodes
  .get(id.0)
  .bind(expr => stepwise_cost(expr.query_cost(width, anchors?), budget))
}

///|
/// Whether an author wrote the two as patterns of their own.
fn MiniSources::are_apart(
  self : MiniSources,
  first : ExprId,
  second : ExprId,
) -> Bool {
  written_apart(self.expressions[first.0].span, self.expressions[second.0].span)
}

///|
/// Where the call that ends `span` starts, after the code of its receiver and
/// the parentheses and comments around that.
fn MiniSources::call_after(
  self : MiniSources,
  receiver : ExprId,
  span : MiniSpan,
) -> Int32 {
  // An expression with the same span is another half of the same call.
  let mut inner = receiver
  while self.expressions[inner.0] is { span: same, node, .. } && same == span {
    match node {
      Apply(child, _) | Instruments(child, _) | Stack([child, ..], ..) =>
        inner = child
      _ => return span.start
    }
  }
  for at = self.expressions[inner.0].span.end {
    guard at < span.end && self.text[at] != '.' else { break at }
    continue mini_comment_end(self.text, at).unwrap_or(at + 1)
  }
}

///|
/// The step that adds the most.
fn BudgetUse::steepest(self : BudgetUse) -> CostStep? {
  let counted = (usage : BudgetUsage) => {
    match usage {
      Measured(used) => used
      Overflow => 1.0 / 0.0
    }
  }
  let mut before = 0.0
  let mut best : (CostStep, Double)? = None
  for step in self.steps {
    let used = counted(step.usage)
    let added = used - before
    if !(best is Some((_, most)) && added <= most) {
      best = Some((step, added))
    }
    before = used
  }
  best.map(pair => pair.0)
}
