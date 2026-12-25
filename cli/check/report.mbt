///|
fn kind_name(kind : @player.ScoreKind) -> String {
  match kind {
    Pattern => "pattern"
    Song => "song"
  }
}

///|
/// `path:line:column: warning: message`, the line editors can jump from.
pub fn Warning::to_text(self : Warning, path~ : String) -> String {
  let { position: { line, column, .. }, message, } = self
  "\{path}:\{line}:\{column}: warning: \{message}"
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
