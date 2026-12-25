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
    PlaybackBudget(_) => "budget-exceeded"
    EntryPeriod => "entry-period"
    Occurrences => "occurrences"
    EuclideanSteps => "euclidean-steps"
    NotationNodes => "notation-nodes"
    VmBudget(_) => "vm-budget"
  }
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
    "budget": ToJson::to_json(detail.budget),
  }
  match detail.usage {
    Measured(used) if !used.is_inf() && !used.is_nan() =>
      fields["used"] = Json::number(used)
    Measured(_) | Overflow => ()
  }
  fields["maximum"] = Json::number(detail.limit)
  if detail.window is Some(window) {
    fields["window"] = {
      "start": Json::string("\{window.start}"),
      "end": Json::string("\{window.end}"),
    }
  }
  if !detail.heaviest.is_empty() {
    fields["heaviest"] = Json::array(
      [
        for share in detail.heaviest => ToJson::to_json(share)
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
    OverLimit(PlaybackBudget(detail) as limit) =>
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
/// `path:line:column: warning: message`, the line editors can jump from.
pub fn Warning::to_text(self : Warning, path~ : String) -> String {
  let { position: { line, column, .. }, message, } = self
  "\{path}:\{line}:\{column}: warning: \{message}"
}

///|
pub fn Warning::to_json(self : Warning) -> Json {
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
/// The report's lines. Paths, names and quoted source are raw in them: only
/// what prints a line knows how to show a line break or a control character.
pub fn Report::to_lines(self : Report, path~ : String) -> Array[String] {
  match self.verdict {
    Accepted(accepted) => {
      let score = accepted.cue.score()
      [
        "\{path}: ok (\{kind_name(score.kind())}, \{score.bpm()} bpm)",
        ..accepted.warnings.map(warning => warning.to_text(path~)),
      ]
    }
    Refused(Unready(Mistake({ line, column, .. }, message))) =>
      ["\{path}:\{line}:\{column}: \{message}"]
    Refused(Unready(OverLimit(PlaybackBudget(detail)))) => {
      let lines = detail.to_lines()
      ["\{path}: \{lines[0]}", ..lines[1:]]
    }
    Refused(refusal) => ["\{path}: \{refusal.message()}"]
  }
}
