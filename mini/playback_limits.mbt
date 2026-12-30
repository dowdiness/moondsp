///|
pub const MAX_EVENTS_PER_QUERY : Int32 = @song.MAX_EVENTS_PER_QUERY

///|
/// What an author would call the culprit, if it has a name of its own.
fn MiniSources::culprit_source(
  self : MiniSources,
  culprit : @score.CostCulprit,
  section? : String,
) -> @song.BudgetSource? {
  match culprit {
    Reference(_, label=Some(name)) => Some(self.layer_source(name, section?))
    Reference(_, label=None) => None
    StackBranch(stack, index) => {
      let written_as = self.stacks.get(stack).map(stack => stack.id)
      self.branch_source(written_as, index, section?)
    }
  }
}

///|
/// Check whether `expr` can be lowered without exponential expansion or
/// excessive recursion depth. Evaluated at zero query width so dense-in-time
/// patterns remain parseable while DAGs that expand entries exponentially
/// (such as `let b = a + a; ...`) or nest too deeply are rejected before
/// lowering. Only a live query has to fit the audio callback's deadline.
fn check_expr_compilable(
  expr : @score.PatternExpr,
  sources : MiniSources,
  anchors? : @score.SourceAnchors,
) -> Unit raise SourceProblem {
  @song.check_expr_limits(
    expr,
    0.0,
    work_limit=CAPTURE_WORK_LIMIT,
    anchors?,
    culprit_source=(culprit, section) => {
      sources.culprit_source(culprit, section?)
    },
    cost_steps=(budget, width, costs, section) => {
      sources.cost_steps(budget, width, costs, section?)
    },
  ) catch {
    err => raise SourceProblem::from_song(err)
  }
}

///|
fn magnitude_limit_error(
  used? : Double,
  source? : @song.BudgetSource,
) -> SourceProblem {
  SourceProblem::from_song(@song.magnitude_limit_error(used?, source?))
}

///|
/// What this source spends in blocks `window` long, or why one query of such a
/// block could cost more than playback affords. Each document is costed as
/// `pattern` lowers it, before it is lowered.
fn ParsedSource::check_limits(
  self : ParsedSource,
  window : @pattern.QueryWindow,
) -> Array[@song.Spending] raise SourceProblem {
  let parts = @song.check_part_limit(self.info.outline.length()) catch {
    err => raise SourceProblem::from_song(err)
  }
  let queries = self.check_query_limits(window.span)
  self.construction.require_compilable()
  if self.body is Pattern(expr) && !expr.can_loop() {
    raise OverLimit(EntryPeriod)
  }
  [
    parts,
    @song.Spending::counted(
      Construction,
      self.construction.visits(),
      CONSTRUCTION_LIMIT,
    ),
    ..queries,
  ]
}

///|
/// Bound the work of one live playback query.
fn ParsedSource::check_query_limits(
  self : ParsedSource,
  span : @time.Rational,
) -> Array[@song.Spending] raise SourceProblem {
  let anchors = self.anchors
  let culprit_source = (culprit, section) => {
    self.info.sources.culprit_source(culprit, section?)
  }
  let cost_steps = (budget, width, costs, section) => {
    self.info.sources.cost_steps(budget, width, costs, section?)
  }
  match self.body {
    Pattern(expr) =>
      @song.check_pattern_limits(
        expr,
        span,
        anchors?,
        culprit_source~,
        cost_steps~,
      ) catch {
        err => raise SourceProblem::from_song(err)
      }
    Arrangement(song, repeating) =>
      @song.check_timeline_limits(
        song,
        ReadOnlyArray::from_array(self.info.outline.map(p => p.section)),
        repeating~,
        span,
        anchors?,
        culprit_source~,
        section_steps=cost_steps,
        arrangement_steps=(budget, usage, width, active) => {
          self.info.cost_steps(budget, usage, width, active, anchors?)
        },
      ) catch {
        err => raise SourceProblem::from_song(err)
      }
  }
}
