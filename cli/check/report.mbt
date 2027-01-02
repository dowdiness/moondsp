///|
pub fn Warning::to_text(self : Warning) -> String {
  let { position: { line, column, .. }, message, } = self
  "Warning at \{line}:\{column}: \{message}"
}

///|
fn advice_line(budget : @song.PlaybackBudget) -> String {
  "  To make room, \{budget.advice()}."
}

///|
/// How near a score that a player accepts is to each limit. Only the nearest
/// one is explained, since the next is easy to ask for after a change.
pub fn AcceptedScore::budget_lines(self : AcceptedScore) -> Array[String] {
  guard! self.budgets is [nearest, .. others]
  let use_ = nearest.explain()
  let place = use_.place().map(place => ", \{place}").unwrap_or("")
  let lines = [
    "It can be played live. The nearest limit is \{nearest.budget}, at \{use_.percent()} (\{use_.figures()})\{place}.",
    ..use_.share_lines(),
  ]
  if nearest.ratio() >= 0.5 {
    lines.append(use_.step_lines())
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
/// The report of a refused score, raw: only what prints a line knows how to show
/// a line break or a control character. It names the path, so that an editor can
/// go to it.
pub fn Refusal::to_lines(self : Refusal, path~ : String) -> Array[String] {
  let place = if self is Unready(_, Some({ line, column, .. })) {
    "\{path}:\{line}:\{column}"
  } else {
    path
  }
  let lines = match self {
    Unready(OverLimit(Song(Budget(use_))), _) =>
      [..use_.refusal_lines(), ..use_.step_lines()]
    _ => [self.message()]
  }
  lines[0] = "\{place}: \{lines[0]}"
  if self
    is Unready(
      OverLimit(Song(Budget({ budget, .. }) | Exhausted(budget, ..))),
      _,
    ) {
    lines.push(advice_line(budget))
  }
  if self is Unready(Answered(_, _, answer), _) {
    lines.append(answer_lines(answer))
  }
  lines
}

///|
/// What is right where a call is wrong.
fn answer_lines(answer : @mini.Answer) -> Array[String] {
  let lines = match answer {
    Meant(calls) => {
      let rows = []
      for call in calls {
        rows.push([call.form(), call.description])
        if call.example is Some(example) {
          rows.push(["", "as in \{example}"])
        }
      }
      entries(rows)
    }
    Among(calls) =>
      ["What can stand here: \{calls.map(call => call.name).join(", ")}."]
    AmongSounds(catalog) =>
      return ["This score can use:", ..sound_names(catalog)]
  }
  [..lines, "Run moondsp without a score for all that a score can say."]
}

///|
/// Every name a score with `catalog` can use, with the author's own first.
fn sound_names(catalog : @palette.Catalog) -> Array[String] {
  let instruments = catalog
    .instruments()
    .filter(each => catalog.names(each.sound))
  let samples = catalog.samples().filter(each => catalog.names(each.sound))
  let group = (label, names : Array[String]) => {
    if names.is_empty() {
      []
    } else {
      ["  \{label}: \{names.join(", ")}"]
    }
  }
  [
    ..group(
      "Written above it",
      [
        for each in instruments if each.origin is Text => each.sound.name()
      ],
    ),
    ..group(
      "From samples.json",
      [
        for each in samples if !each.sound.is_built_in() => each.sound.name()
      ],
    ),
    ..group(
      "Drums and instruments",
      [
        for each in instruments if each.origin is Host => each.sound.name()
      ],
    ),
    ..group(
      "Samples",
      [
        for each in samples if each.sound.is_built_in() => each.sound.name()
      ],
    ),
  ]
}
