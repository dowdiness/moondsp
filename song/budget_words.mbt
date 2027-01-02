///|
/// Named as a report's tables name them, such as `arp in chorus`.
pub impl Show for BudgetSource with fn output(self, logger) {
  match self {
    Section(name~) => logger <+ "section \{name}"
    Layer(section~, name~, line~) => {
      logger <+ "\{excerpt(name[:])}\{within(section)}"
      if line is Some(line) {
        logger <+ " (line \{line})"
      }
    }
    Branch(section~, line~, column=_, name~) =>
      logger <+ "\{name}\{within(section)} (line \{line})"
    StackBranch(section~, index~) =>
      logger <+ "stack item \{index}\{within(section)}"
    PoolFollowers(pool~) => logger <+ "signals on held \{pool} notes"
    SoundAfter(name~) => logger <+ "values of .\{name}"
  }
}

///|
fn within(section : String?) -> String {
  match section {
    Some(name) => " in \{name}"
    None => ""
  }
}

///|
/// What the author would call it.
pub fn PlaybackBudget::label(self : PlaybackBudget) -> String {
  match self {
    EventsPerBlock => "notes at once"
    QueryWork => "pattern work"
    QueryCalls => "pattern lookups"
    EmittedRows => "note copies"
    BlockReads => "control reads"
    QueryPasses => "pattern steps"
    QueryDepth => "nesting"
    TimePrecision => "time precision"
    TextLength => "text"
    SongParts => "parts"
    Construction => "notation"
    Members => "layers"
    CompiledSize => "compiled size"
    Comparison => "edit matching"
  }
}

///|
/// How the author can spend less of it.
pub fn PlaybackBudget::advice(self : PlaybackBudget) -> String {
  match self {
    EventsPerBlock | EmittedRows =>
      "lower a *n, .ply or .fast, or play fewer layers together"
    BlockReads =>
      "use fewer controls such as .gain and .lpf, or fewer notes at once"
    QueryWork | QueryCalls | QueryPasses =>
      "play fewer layers together, or transform them less"
    QueryDepth => "put fewer transforms and lets inside one another"
    TimePrecision => "divide time into simpler fractions"
    TextLength => "shorten the source"
    SongParts => "use fewer parts, or leave fewer gaps between them"
    Construction =>
      "write fewer notes and transforms, counting each use of a let"
    Members => "stack fewer patterns and chord notes, or use fewer parts"
    CompiledSize =>
      "write fewer notes, or name a phrase with let where it repeats"
    Comparison => "name the phrases of a layer with let, or play fewer layers"
  }
}

///|
pub impl Show for PlaybackBudget with fn output(self, logger) {
  logger.write_string(self.label())
}

///|
#internal(mini_lowering)
pub fn format_bound_number(value : Double) -> String {
  if value.is_nan() || value.is_inf() || value >= 1.0e15 || value <= -1.0e15 {
    value.to_string()
  } else {
    value.ceil().to_int64().to_string()
  }
}

///|
/// Where most of it is spent. A window far shorter than a cycle is a moment,
/// mostly one where two parts meet.
fn format_cycle_window(window : @time.Span) -> String {
  let (start, end) = (window.start.to_double(), window.end.to_double())
  if end - start < 0.1 {
    let hundredths = ((start + end) * 50.0).round() / 100.0
    "around cycle \{hundredths}"
  } else {
    "in cycles \{window.start.floor()}..\{window.end.ceil()}"
  }
}

///|
/// The most demanding stretch, such as `in cycles 12..20`. A pattern has none.
pub fn BudgetUse::place(self : BudgetUse) -> String? {
  self.window.map(format_cycle_window)
}

///|
/// The share of the limit that is used.
pub fn Spending::percent(self : Spending) -> String {
  self.usage.shown().percent(self.limit)
}

///|
/// The share of the limit that `figures` shows.
pub fn BudgetUse::percent(self : BudgetUse) -> String {
  self.usage.shown().percent(self.limit)
}

///|
/// A count, as `figures` shows it.
#internal(mini_lowering)
pub fn BudgetUsage::shown(self : BudgetUsage) -> BudgetUsage {
  match self {
    Measured(used) => Measured(used.ceil())
    Overflow => Overflow
  }
}

///|
/// Rounded down, so that nothing reads 100% before it is.
fn BudgetUsage::percent(self : BudgetUsage, limit : Double) -> String {
  match self {
    Measured(used) => {
      let percent = (used * 100.0 / limit).floor()
      if percent == 0.0 {
        "under 1%"
      } else {
        "\{format_bound_number(percent)}%"
      }
    }
    Overflow => "overflow"
  }
}

///|
/// The figures, such as `7116 of 8192`.
pub fn BudgetUse::figures(self : BudgetUse) -> String {
  let limit = format_bound_number(self.limit)
  match self.usage {
    Measured(used) => "\{format_bound_number(used)} of \{limit}"
    Overflow => "overflow, limit \{limit}"
  }
}

///|
/// What spends the most of it, in lines of their own.
pub fn BudgetUse::share_lines(self : BudgetUse) -> Array[String] {
  let shares = [
    for share in self.heaviest => {
      ("\{share.source}", share.usage.percent(self.limit))
    }
  ]
  match shares {
    [] => []
    [(only, _)] => ["  The largest share comes from \{only}."]
    _ => {
      let widest = column => {
        shares.iter().map(column).map(String::length).fold(init=0, Int32::max)
      }
      let (names, figures) = (widest(s => s.0), widest(s => s.1))
      [
        "  The largest shares come from:",
        ..shares.map(share => {
          "    \{share.0.pad_end(names, ' ')}  \{share.1.pad_start(figures, ' ')}"
        }),
      ]
    }
  }
}

///|
/// How the heaviest way through the score adds up, in lines of their own. A
/// single step says no more than the figures.
pub fn BudgetUse::step_lines(self : BudgetUse) -> Array[String] {
  guard self.steps.length() > 1 else { return [] }
  let rows = [
    for step in self.steps => {
      let place = match step.position {
        Some({ line, column, .. }) => "\{line}:\{column}"
        None => ""
      }
      let count = match step.usage {
        Measured(used) => format_bound_number(used)
        Overflow => "overflow"
      }
      (place, step.code, count)
    }
  ]
  let widest = column => {
    rows.iter().map(column).map(String::length).fold(init=0, Int32::max)
  }
  let (places, codes, counts) = (
    widest(r => r.0),
    widest(r => r.1),
    widest(r => r.2),
  )
  [
    "  How it adds up along the heaviest single pattern:",
    ..rows.map(row => {
      "    \{row.0.pad_start(places, ' ')}  \{row.1.pad_end(codes, ' ')}  \{row.2.pad_start(counts, ' ')}"
    }),
  ]
}

///|
/// What is over its limit, then each source when there are several.
pub fn BudgetUse::refusal_lines(self : BudgetUse) -> Array[String] {
  let subject = match self.heaviest[:] {
    [only] => "\{only.source}"
    _ => "the score"
  }
  let percent = if self.usage is Measured(_) {
    ", \{self.percent()}"
  } else {
    ""
  }
  let place = match self.place() {
    Some(place) => " \{place}"
    None => ""
  }
  let refused = "\{subject} is over the limit for \{self.budget} (\{self.figures()}\{percent})\{place}"
  if self.heaviest is [_] {
    [refused]
  } else {
    [refused, ..self.share_lines()]
  }
}

///|
pub impl Show for BudgetUse with fn output(self, logger) {
  logger.write_string(self.refusal_lines().join("\n"))
}

///|
pub extend BudgetUse with Show::{to_string}

///|
const EXCERPT : Int32 = 28

///|
fn excerpt(code : StringView) -> String {
  let text = code
    .split(" ")
    .flat_map(word => word.split("\n"))
    .flat_map(word => word.split("\t"))
    .map(word => word.trim())
    .filter(word => !word.is_empty())
    .collect()
    .join(" ")
  let chars = text.to_array()
  if chars.length() <= EXCERPT {
    text
  } else {
    "\{String::from_array(chars[:EXCERPT - 1]).trim_end()}…"
  }
}
