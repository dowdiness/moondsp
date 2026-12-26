///|
/// What a report calls the score, as in `A song at 84 bpm`.
pub fn score_text(kind : @player.ScoreKind, bpm : Double) -> String {
  let kind = match kind {
    Pattern => "pattern"
    Song => "song"
  }
  "A \{kind} at \{bpm} bpm"
}

///|
pub fn Warning::to_text(self : Warning) -> String {
  let { position: { line, column, .. }, message, } = self
  "Warning at \{line}:\{column}: \{message}"
}

///|
fn advice_line(budget : @mini.PlaybackBudget) -> String {
  "  To make room, \{budget.advice()}."
}

///|
/// How near a score that a player accepts is to each limit. Only the nearest
/// one is explained, since the next is easy to ask for after a change.
/// `budgets` are those of an `AcceptedScore`.
pub fn budget_lines(
  budgets : Array[@mini.Spending],
  sample_rate~ : Int32,
  block_size~ : Int32,
) -> Array[String] {
  guard! budgets is [nearest, .. others]
  let format = if (sample_rate, block_size) == (48000, 128) {
    ""
  } else {
    " at \{sample_rate} Hz with \{block_size}-frame blocks"
  }
  let use_ = nearest.explain()
  let place = use_.place().map(place => ", \{place}").unwrap_or("")
  let lines = [
    "It can be played live\{format}. The nearest limit is \{nearest.budget}, at \{use_.percent()} (\{use_.figures()})\{place}.",
    ..use_.share_lines(),
  ]
  if nearest.ratio() >= 0.5 {
    lines.push(advice_line(nearest.budget))
  }
  let near = [
    for other in others if other.ratio() >= 0.1 => {
      "\{other.budget} \{other.percent()}"
    }
  ]
  let far = [ for other in others if other.ratio() < 0.1 => "\{other.budget}" ]
  if !near.is_empty() {
    lines.push("  Other limits: \{near.join(", ")}.")
  }
  if !far.is_empty() {
    lines.push("  Under 10%: \{far.join(", ")}.")
  }
  lines
}

///|
/// The report's lines. Paths, names and quoted source are raw in them: only
/// what prints a line knows how to show a line break or a control character.
/// Only a refusal names the path, so that an editor can go to it.
pub fn Report::to_lines(self : Report, path~ : String) -> Array[String] {
  let { sample_rate, block_size, verdict, } = self
  match verdict {
    Accepted(accepted) => {
      let score = accepted.cue.score()
      [
        "\{score_text(score.kind(), score.bpm())}.",
        ..accepted.warnings.map(Warning::to_text),
        "",
        ..budget_lines(accepted.budgets, sample_rate~, block_size~),
      ]
    }
    Refused(refusal) => {
      let place = if refusal is Unready(_, Some({ line, column, .. })) {
        "\{path}:\{line}:\{column}"
      } else {
        path
      }
      let lines = match refusal {
        Unready(OverLimit(Budget(use_)), _) => use_.refusal_lines()
        _ => [refusal.message()]
      }
      lines[0] = "\{place}: \{lines[0]}"
      if refusal
        is Unready(OverLimit(Budget({ budget, .. }) | Exhausted(budget, _)), _) {
        lines.push(advice_line(budget))
      }
      lines
    }
  }
}
