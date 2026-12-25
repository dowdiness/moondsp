///|
/// Logical visits when lowering material, independent of the render window.
const CONSTRUCTION_LIMIT : Int32 = 16384

///|
priv struct Construction {
  roots : Array[(Int32, Int32)]
}

///|
/// Only material roots expand. An unused declaration may exceed the limit.
fn Construction::require_compilable(
  self : Construction,
  limit~ : Int32 = CONSTRUCTION_LIMIT,
) -> Unit raise SourceProblem {
  let mut remaining = limit
  for (at, visits) in self.roots {
    guard visits <= remaining else { raise OverLimit(ConstructionWork(at)) }
    remaining -= visits
  }
}

///|
/// A definition can be unused. Keep an over-budget summary without rejecting
/// it or expanding it. Both operands are capped, even for a doubling DAG.
fn add_visits(left : Int32, right : Int32) -> Int32 {
  (left + right).min(CONSTRUCTION_LIMIT + 1)
}

///|
fn[W] NotationSyntax::visits(
  self : NotationSyntax[W],
  word : (W) -> Int32,
) -> Int32 {
  fn walk(layers : Array[NotationLayer[W]]) -> Int32 {
    let mut cost = 1
    for layer in layers {
      cost = add_visits(cost, 1)
      for step in layer.steps.all() {
        let body = match step.body {
          Rest(_) => 1
          Word(value, _) => word(value)
          Group(inner, _) => walk(inner)
        }
        cost = add_visits(cost, body)
        cost = add_visits(cost, step.modifiers.length())
      }
    }
    cost
  }
  walk(self.layers)
}

///|
fn Parser::expanded_visits(self : Parser, node : ResolvedMiniExprNode) -> Int32 {
  fn visits(id : ExprId) -> Int32 {
    self.expressions[id.0].visits
  }
  let children = match node {
    Sounds(syntax) => syntax.visits(_ => 1)
    Notes(syntax) => syntax.visits(_ => 1)
    Chords(syntax) => syntax.visits(chord => 1 + chord.notes.length())
    Silence => 0
    Reference(_, definition) => visits(definition.body)
    Stack(ids) => ids.fold(init=0, (sum, id) => add_visits(sum, visits(id)))
    Instruments(base, syntax) => add_visits(visits(base), syntax.visits(_ => 1))
    Apply(base, transform) => {
      let other = match transform {
        Every(_, branch) | Jux(branch) => visits(branch)
        Slice(_, syntax) => syntax.visits(_ => 1)
        Control(_, Steps(syntax)) => syntax.visits(_ => 1)
        Control(_, Number(_)) => 1
        Control(_, Signal(signal)) =>
          if signal.rate == @pattern.TimeScale::unit() {
            1
          } else {
            2
          }
        Timing(_) | Transpose(_) | Degrade(_) => 0
      }
      add_visits(visits(base), other)
    }
  }
  add_visits(1, children)
}

///|
fn Parser::resolve_material(self : Parser) -> ExprId raise SourceProblem {
  let root = self.resolve(self.parse_syntax_expr())
  let expr = self.expressions[root.0]
  self.construction.roots.push((expr.span.start, expr.visits))
  root
}

///|
/// Each layer may optionally start with `$:`.
fn Parser::resolve_layers(
  self : Parser,
) -> (ExprId, Array[TopLine]) raise SourceProblem {
  let roots : Array[ExprId] = []
  let lines : Array[TopLine] = []
  while true {
    self.skip_whitespace()
    if self.at_dollar_prefix() {
      let dollar_at = self.pos
      self.pos += 2
      self.skip_whitespace()
      guard !self.at_end() && !self.at_dollar_prefix() else {
        raise Mistake(dollar_at, "$: requires an expression")
      }
    }
    let start = self.pos
    let root = self.resolve_material()
    roots.push(root)
    lines.push({ root, span: { start, end: self.pos, }, })
    let saw_newline = self.skip_whitespace_saw_newline()
    if self.at_end() {
      break
    }
    guard saw_newline else {
      raise Mistake(
        self.pos,
        "unexpected trailing input '\{self.input[self.pos:].to_owned()}'",
      )
    }
  }
  let root = if roots.length() == 1 {
    roots[0]
  } else {
    let start = self.expressions[roots[0].0].span.start
    self.append_expression({ start, end: self.pos, }, Stack(roots))
  }
  (root, lines)
}
