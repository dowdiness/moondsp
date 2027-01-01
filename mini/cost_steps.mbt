///|
/// Build a pure cost-step DAG rooted at `root`, memoized on `(id, call)` so
/// shared `let` bindings stay linear in expression count.
fn MiniSources::build_step_node(
  self : MiniSources,
  root : ExprId,
  memo : Map[(Int32, Int32?), @song.CostStepNode],
) -> @song.CostStepNode {
  fn build(id : ExprId, call : Int32?) -> @song.CostStepNode {
    let key = (id.0, call)
    if memo.get(key) is Some(cached) {
      return cached
    }
    let { span, dot, node, .. } = self.expressions[id.0]
    let next : @song.StepNext = match node {
      Reference(_, { body, .. }) => Chain(build(body, dot))
      Stack([only], ..) => Chain(build(only, dot))
      Stack([first, .. rest], ..) =>
        Branches(
          ReadOnlyArray::from_array(
            [build(first, dot), ..rest.map(child => build(child, dot))],
          ),
        )
      Cat([only]) => Chain(build(only.0, dot))
      Cat(parts) =>
        Branches(
          ReadOnlyArray::from_array(parts.map(part => build(part.0, dot))),
        )
      Apply(child, _) | Instruments(child, _) => Chain(build(child, dot))
      Sounds(_) | Notes(_, ..) | Chords(_) | Silence | Stack([], ..) => End
    }
    let is_step = match dot {
      // Another half of the same call.
      Some(_) => dot != call
      None => !(node is (Reference(_, _) | Stack([_], ..)))
    }
    let label : @song.CostStepLabel? = if is_step {
      let written = self.harmonies.get(id).unwrap_or(span)
      let start = dot.unwrap_or(written.start)
      let code = match node {
        Stack(branches, ..) if dot is None =>
          "\{branches.length()} patterns together"
        _ => excerpt(self.text[start:written.end])
      }
      let pos = TextPosition(self.text, start)
      Some({
        position: { at: pos.at, line: pos.line, column: pos.column, },
        code,
      })
    } else {
      None
    }
    let built : @song.CostStepNode = { expr: self.nodes[id.0], label, next, }
    memo[key] = built
    built
  }
  build(root, None)
}

///|
/// Extract the pure cost-step DAG for `section` (`None` for a single pattern).
fn MiniSources::step_root(
  self : MiniSources,
  section : String?,
) -> @song.CostStepNode? {
  self.roots.get(section).map(root => self.build_step_node(root, Map([])))
}

///|
/// Extract pure cost-step DAGs for all roots (single pattern or all sections),
/// sharing memoized nodes across sections.
fn MiniSources::step_roots(
  self : MiniSources,
) -> Map[String?, @song.CostStepNode] {
  let memo : Map[(Int32, Int32?), @song.CostStepNode] = Map([])
  let roots : Map[String?, @song.CostStepNode] = Map([])
  for section, id in self.roots {
    roots[section] = self.build_step_node(id, memo)
  }
  roots
}
