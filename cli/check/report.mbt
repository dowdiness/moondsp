///|
const SCHEMA : Int32 = 1

///|
fn Refusal::stage(self : Refusal) -> String {
  match self {
    Unready(_) => "draft"
    OffTempo(_) => "compile"
    Uncued(_) => "admission"
  }
}

///|
fn kind_name(kind : @player.ScoreKind) -> String {
  match kind {
    Pattern => "pattern"
    Song => "song"
  }
}

///|
fn limit_name(limit : @mini.SourceLimit) -> String {
  match limit {
    Length => "length"
    Nesting(_) => "nesting"
    ConstructionWork(_) => "construction-work"
    ScoreCapacity(_) => "score-capacity"
    PatternBudget(_) => "pattern-budget"
    ArrangementBudget(_) => "arrangement-budget"
    EntryPeriod => "entry-period"
    Occurrences => "occurrences"
    EuclideanSteps => "euclidean-steps"
    NotationNodes => "notation-nodes"
  }
}

///|
fn budget_name(budget : @mini.PlaybackBudget) -> String {
  match budget {
    EventsPerBlock => "events-per-block"
    QueryCalls => "query-calls"
    EmittedRows => "emitted-rows"
    BlockReadBudget => "block-read-budget"
    QueryPasses => "query-passes"
    QueryDepth => "query-depth"
    TimePrecision => "time-precision"
    @mini.PlaybackBudget::.. => budget.label()
  }
}

///|
fn budget_share_json(share : @mini.BudgetShare) -> Json {
  let fields : Map[String, Json] = Map([])
  if share.section is Some(section) {
    fields["section"] = Json::string(section)
  }
  if share.layer is Some(layer) {
    fields["layer"] = Json::string(layer)
  }
  if !share.used.is_inf() && !share.used.is_nan() {
    fields["used"] = Json::number(share.used)
  }
  Json::object(fields)
}

///|
fn budget_problem_json(
  limit : @mini.SourceLimit,
  detail : @mini.BudgetExceeded,
  message : Json,
) -> Json {
  let fields : Map[String, Json] = {
    "kind": "over-limit",
    "limit": Json::string(limit_name(limit)),
    "budget": Json::string(budget_name(detail.budget)),
  }
  if detail.used is Some(used) && !used.is_inf() && !used.is_nan() {
    fields["used"] = Json::number(used)
  }
  fields["maximum"] = Json::number(detail.limit)
  if detail.window is Some(window) {
    fields["window"] = {
      "start": Json::string(window.start_text()),
      "end": Json::string(window.end_text()),
    }
  }
  if !detail.heaviest.is_empty() {
    fields["heaviest"] = Json::array(
      [
        for share in detail.heaviest => budget_share_json(share)
      ],
    )
  }
  fields["message"] = message
  Json::object(fields)
}

///|
fn Problem::to_json(self : Problem) -> Json {
  let message = Json::string(self.message())
  match self {
    Mistake(position, _) =>
      {
        "kind": "mistake",
        "at": Json::number(position.at.to_double()),
        "line": Json::number(position.line.to_double()),
        "column": Json::number(position.column.to_double()),
        "message": message,
      }
    OverLimit(ConstructionWork(at) as limit)
    | OverLimit(ScoreCapacity(at) as limit) =>
      {
        "kind": "over-limit",
        "limit": Json::string(limit_name(limit)),
        "at": Json::number(at.to_double()),
        "message": message,
      }
    OverLimit(Nesting(depth) as limit) =>
      {
        "kind": "over-limit",
        "limit": Json::string(limit_name(limit)),
        "depth": Json::number(depth.to_double()),
        "message": message,
      }
    OverLimit(PatternBudget(detail) as limit)
    | OverLimit(ArrangementBudget(detail) as limit) =>
      budget_problem_json(limit, detail, message)
    OverLimit(limit) =>
      {
        "kind": "over-limit",
        "limit": Json::string(limit_name(limit)),
        "message": message,
      }
    Internal(_) => { "kind": "internal", "message": message }
  }
}

///|
fn Refusal::to_json(self : Refusal) -> Json {
  let message = Json::string(self.message())
  match self {
    Unready(problem) => problem.to_json()
    OffTempo(_) => { "kind": "tempo", "message": message }
    Uncued(_) => { "kind": "admission", "message": message }
  }
}

///|
fn Warning::to_json(self : Warning) -> Json {
  {
    "at": Json::number(self.position.at.to_double()),
    "line": Json::number(self.position.line.to_double()),
    "column": Json::number(self.position.column.to_double()),
    "message": Json::string(self.message),
  }
}

///|
pub fn Report::to_json(self : Report, path~ : String) -> Json {
  let json : Map[String, Json] = {
    "schema": Json::number(SCHEMA.to_double()),
    "command": "check",
    "path": Json::string(path),
    "accepted": Json::boolean(self.verdict is Accepted(_)),
    "format": {
      "sample_rate": Json::number(self.sample_rate.to_double()),
      "block_size": Json::number(self.block_size.to_double()),
    },
  }
  match self.verdict {
    Accepted(accepted) => {
      let score = accepted.cue.score()
      json["kind"] = Json::string(kind_name(score.kind()))
      json["bpm"] = Json::number(score.bpm())
      json["warnings"] = Json::array(accepted.warnings.map(Warning::to_json))
    }
    Refused(refusal) => {
      json["stage"] = Json::string(refusal.stage())
      json["problem"] = refusal.to_json()
    }
  }
  Json::object(json)
}

///|
pub fn Report::to_text(self : Report, path~ : String) -> String {
  match self.verdict {
    Accepted(accepted) => {
      let score = accepted.cue.score()
      let lines = [
        "\{path}: ok (\{kind_name(score.kind())}, \{score.bpm()} bpm)",
      ]
      for warning in accepted.warnings {
        lines.push(
          "\{path}:\{warning.position.line}:\{warning.position.column}: warning: \{warning.message}",
        )
      }
      lines.join("\n")
    }
    Refused(Unready(Mistake(position, message))) =>
      "\{path}:\{position.line}:\{position.column}: \{message}"
    Refused(refusal) => "\{path}: \{refusal.message()}"
  }
}
