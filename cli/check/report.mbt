///|
const SCHEMA : Int32 = 1

///|
fn Stage::name(self : Stage) -> String {
  match self {
    Draft => "draft"
    Compile => "compile"
    Admission => "admission"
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
    PatternExpansion => "pattern-expansion"
    ArrangementExpansion => "arrangement-expansion"
    EntryPeriod => "entry-period"
    Occurrences => "occurrences"
    EuclideanSteps => "euclidean-steps"
    NotationNodes => "notation-nodes"
  }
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
    OverLimit(Nesting(depth) as limit) =>
      {
        "kind": "over-limit",
        "limit": Json::string(limit_name(limit)),
        "depth": Json::number(depth.to_double()),
        "message": message,
      }
    OverLimit(limit) =>
      {
        "kind": "over-limit",
        "limit": Json::string(limit_name(limit)),
        "message": message,
      }
    Internal(_) => { "kind": "internal", "message": message }
    Tempo(_) => { "kind": "tempo", "message": message }
    Admission(_) => { "kind": "admission", "message": message }
  }
}

///|
pub fn Report::to_json(self : Report, path~ : String) -> Json {
  let json : Map[String, Json] = {
    "schema": Json::number(SCHEMA.to_double()),
    "command": "check",
    "path": Json::string(path),
    "accepted": Json::boolean(self.verdict is Accepted(..)),
    "format": {
      "sample_rate": Json::number(self.sample_rate.to_double()),
      "block_size": Json::number(self.block_size.to_double()),
    },
  }
  match self.verdict {
    Accepted(kind~, bpm~) => {
      json["kind"] = Json::string(kind_name(kind))
      json["bpm"] = Json::number(bpm)
    }
    Refused(stage, problem) => {
      json["stage"] = Json::string(stage.name())
      json["problem"] = problem.to_json()
    }
  }
  Json::object(json)
}

///|
pub fn Report::to_text(self : Report, path~ : String) -> String {
  match self.verdict {
    Accepted(kind~, bpm~) => "\{path}: ok (\{kind_name(kind)}, \{bpm} bpm)"
    Refused(_, Mistake(position, message)) =>
      "\{path}:\{position.line}:\{position.column}: \{message}"
    Refused(_, problem) => "\{path}: \{problem.message()}"
  }
}
