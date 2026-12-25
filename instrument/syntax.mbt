///|
/// An instrument, or a process once its params have values. Every name in it has
/// been found, so what is left to go wrong is what the numbers are.
priv struct Body {
  lets : Array[Expr]
  output : Expr
}

///|
/// A calculation with a name. Each written call is a separate one.
priv struct Process {
  params : Array[Param]
  body : Body
}

///|
priv struct Param {
  name : String
  /// Its value when a call gives none.
  usual : Double?
}

///|
priv struct Expr {
  kind : ExprKind
  at : Int32
}

///|
priv enum ExprKind {
  Number(Double)
  /// A param of the body, or after them one of its `let`s.
  Local(Int32)
  Note(NoteValue)
  /// A value for each param. A process can only call one above it, so none can
  /// reach itself.
  Process(Process, Array[Expr])
  Ready(Ready, Array[Expr])
  /// Taken from left to right.
  Chain(Expr, Array[(Op, Expr)])
}

///|
priv enum Op {
  Add
  Subtract
  Multiply
  Divide
}

///|
/// What an instrument can know about the note it plays.
priv enum NoteValue {
  /// In hertz.
  Pitch
  /// 1 for the length of the note, then 0.
  Held
}

///|
priv struct Arg {
  /// `None` when the param is known by its place.
  name : String?
  at : Int32
  value : Expr
}

///|
/// A stack has an end, and the one of a browser is short.
const MAX_NESTING : Int32 = 128

///|
priv struct Reader {
  text : String
  mut at : Int32
  mut nesting : Int32
  /// The processes above this place.
  processes : Map[String, Process]
  /// The params and `let`s of the body being read.
  mut names : Array[String]
  /// Only an instrument knows its note. What a process depends on is in its
  /// params.
  mut has_note : Bool
}

///|
fn Reader::Reader(text : String) -> Reader {
  { text, at: 0, nesting: 0, processes: Map([]), names: [], has_note: false, }
}

///|
fn[T] Reader::fail(
  self : Reader,
  message : String,
) -> T raise @mini.SourceProblem {
  raise Mistake(self.at, message)
}

///|
fn Reader::skip_space(self : Reader) -> Unit {
  self.at = for rest = self.text[self.at:] {
    lexmatch rest {
      (re"^[ \t\r\n]+", after=next) => continue next
      (re"^//[^\n]*", after=next) => continue next
      (re"^/\*([^*]|\*+[^*/])*\*+/", after=next) => continue next
      _ => break self.text.length() - rest.length()
    }
  }
}

///|
/// The word at the current place, without taking it. Empty when there is none.
fn Reader::word(self : Reader) -> String {
  self.skip_space()
  lexmatch self.text[self.at:] {
    (re"^[A-Za-z_][A-Za-z0-9_]*" as word, after=_) => word.to_owned()
    _ => ""
  }
}

///|
fn Reader::take_word(self : Reader, word : String) -> Bool {
  guard self.word() == word else { return false }
  self.at += word.length()
  true
}

///|
fn Reader::take_symbol(self : Reader, symbol : String) -> Bool {
  self.skip_space()
  guard self.text[self.at:].has_prefix(symbol) else { return false }
  self.at += symbol.length()
  true
}

///|
/// What stands at the current place, to show it to the author.
fn Reader::found(self : Reader) -> String {
  match self.word() {
    "" if self.text[self.at:].has_prefix("/*") => "a comment that does not end"
    "" =>
      match self.text[self.at:].iter().head() {
        Some(char) => "'\{char}'"
        None => "the end of the text"
      }
    word => "'\{word}'"
  }
}

///|
fn Reader::symbol(
  self : Reader,
  symbol : String,
) -> Unit raise @mini.SourceProblem {
  guard self.take_symbol(symbol) else {
    self.fail("expected '\{symbol}', found \{self.found()}")
  }
}

///|
/// Words with a meaning of their own. Nothing else can be called one of them.
fn is_reserved(word : String) -> Bool {
  word is ("instrument" | "process" | "let" | "output" | "note")
}

///|
fn Reader::name(
  self : Reader,
  wanted : String,
) -> (String, Int32) raise @mini.SourceProblem {
  let word = self.word()
  guard word != "" else {
    self.fail("expected \{wanted}, found \{self.found()}")
  }
  guard !is_reserved(word) else {
    self.fail("'\{word}' is a word of the notation; choose another name")
  }
  let at = self.at
  self.at += word.length()
  (word, at)
}

///|
/// Sums and differences.
fn Reader::expr(self : Reader) -> Expr raise @mini.SourceProblem {
  self.chain(() => self.product(), "+", Add, "-", Subtract)
}

///|
fn Reader::product(self : Reader) -> Expr raise @mini.SourceProblem {
  self.chain(() => self.atom(), "*", Multiply, "/", Divide)
}

///|
fn Reader::chain(
  self : Reader,
  item : () -> Expr raise @mini.SourceProblem,
  one : String,
  first : Op,
  other : String,
  second : Op,
) -> Expr raise @mini.SourceProblem {
  let start = item()
  let rest = []
  for ;; {
    let op = if self.take_symbol(one) {
      first
    } else if self.take_symbol(other) {
      second
    } else {
      break
    }
    rest.push((op, item()))
  }
  if rest.is_empty() {
    start
  } else {
    { kind: Chain(start, rest), at: start.at, }
  }
}

///|
fn Reader::atom(self : Reader) -> Expr raise @mini.SourceProblem {
  self.skip_space()
  guard self.nesting < MAX_NESTING else {
    self.fail("this is nested deeper than \{MAX_NESTING}")
  }
  self.nesting += 1
  let atom = self.nested_atom()
  self.nesting -= 1
  atom
}

///|
fn Reader::nested_atom(self : Reader) -> Expr raise @mini.SourceProblem {
  let at = self.at
  if self.take_symbol("(") {
    let inner = self.expr()
    self.symbol(")")
    return inner
  }
  if self.take_symbol("-") {
    let below : Expr = { kind: Number(-1.0), at, }
    return { kind: Chain(below, [(Multiply, self.atom())]), at, }
  }
  if self.number() is Some(value) {
    return { kind: Number(value), at, }
  }
  let word = self.word()
  guard word != "" && (word == "note" || !is_reserved(word)) else {
    self.fail("expected a value, found \{self.found()}")
  }
  self.at += word.length()
  if word == "note" {
    guard self.has_note else {
      raise Mistake(at, "a process cannot read a note; give it a param")
    }
    return { kind: Note(self.note_value()), at, }
  }
  if !self.take_symbol("(") {
    guard self.names.search(word) is Some(index) else {
      raise Mistake(at, "there is no value '\{word}' above this line")
    }
    return { kind: Local(index), at, }
  }
  let kind : ExprKind = if self.processes.get(word) is Some(process) {
    let args = self.list(() => self.arg())
    Process(process, arguments(word, process.params, args, at~))
  } else if ready(word) is Some(ready) {
    let args = self.list(() => self.arg())
    Ready(ready, arguments(word, ready.params, args, at~))
  } else {
    raise Mistake(at, "there is no process or part '\{word}' above this line")
  }
  { kind, at, }
}

///|
/// The value of each param.
fn arguments(
  name : String,
  params : Array[Param],
  args : Array[Arg],
  at~ : Int32,
) -> Array[Expr] raise @mini.SourceProblem {
  let given : Array[Expr?] = Array::make(params.length(), None)
  for i, arg in args {
    let place = match arg.name {
      Some(word) =>
        params
        .search_by(param => param.name == word)
        .unwrap_or_error(
          @mini.SourceProblem::Mistake(arg.at, "'\{name}' has no '\{word}'"),
        )
      None => {
        guard i < params.length() else {
          raise Mistake(
            arg.at,
            "'\{name}' takes no more than \{params.length()} values",
          )
        }
        guard i == 0 || args[i - 1].name is None else {
          raise Mistake(
            arg.at,
            "a value without a name comes before the named ones",
          )
        }
        i
      }
    }
    guard given[place] is None else {
      raise Mistake(arg.at, "'\{params[place].name}' is given twice")
    }
    given[place] = Some(arg.value)
  }
  [
    for i, param in params => {
      match (given[i], param.usual) {
        (Some(value), _) => value
        (None, Some(usual)) => { kind: Number(usual), at, }
        (None, None) => raise Mistake(at, "'\{name}' needs '\{param.name}'")
      }
    }
  ]
}

///|
/// The rest of `(a, b)`.
fn[T] Reader::list(
  self : Reader,
  item : () -> T raise @mini.SourceProblem,
) -> Array[T] raise @mini.SourceProblem {
  let items = []
  if self.take_symbol(")") {
    return items
  }
  for ;; {
    items.push(item())
    if !self.take_symbol(",") {
      self.symbol(")")
      break items
    }
  }
}

///|
/// `value` or `name: value`.
fn Reader::arg(self : Reader) -> Arg raise @mini.SourceProblem {
  let word = self.word()
  let at = self.at
  if word != "" {
    self.at += word.length()
    if self.take_symbol(":") {
      return { name: Some(word), at, value: self.expr(), }
    }
    self.at = at
  }
  { name: None, at, value: self.expr(), }
}

///|
/// Times are kept in seconds and frequencies in hertz.
fn Reader::number(self : Reader) -> Double? raise @mini.SourceProblem {
  lexmatch self.text[self.at:] {
    (re"^[0-9]+(\.[0-9]+)?" as digits, after=rest) => {
      let number = @string.parse_double(digits) catch {
        _ => self.fail("this number is too large")
      }
      let unit = lexmatch rest {
        (re"^[A-Za-z_]+" as unit, after=_) => unit.to_owned()
        _ => ""
      }
      let scale = match unit {
        "" | "hz" | "s" => 1.0
        "ms" => 0.001
        _ => {
          self.at += digits.length()
          self.fail("unknown unit '\{unit}'; use 'hz', 's' or 'ms'")
        }
      }
      guard fits(number * scale) else { self.fail("this number is too large") }
      self.at += digits.length() + unit.length()
      Some(number * scale)
    }
    _ => None
  }
}

///|
fn Reader::note_value(self : Reader) -> NoteValue raise @mini.SourceProblem {
  self.symbol(".")
  if self.take_word("pitch") {
    Pitch
  } else if self.take_word("held") {
    Held
  } else {
    self.fail("a note has 'pitch' and 'held', found \{self.found()}")
  }
}

///|
/// `{ let a = ...; output ...; }`, which can read `params` and, for an
/// instrument, its note.
fn Reader::body(
  self : Reader,
  params : Array[String],
  has_note~ : Bool,
) -> Body raise @mini.SourceProblem {
  self.names = params
  self.has_note = has_note
  self.symbol("{")
  let lets = []
  while self.take_word("let") {
    let (name, at) = self.name("a name")
    guard !self.names.contains(name) else {
      raise Mistake(at, "'\{name}' is already defined")
    }
    self.symbol("=")
    lets.push(self.expr())
    self.symbol(";")
    self.names.push(name)
  }
  guard self.take_word("output") else {
    self.fail("expected 'let' or 'output', found \{self.found()}")
  }
  let output = self.expr()
  self.symbol(";")
  self.symbol("}")
  { lets, output, }
}

///|
fn Reader::param(
  self : Reader,
  names : Array[String],
) -> Param raise @mini.SourceProblem {
  let (name, at) = self.name("a param name")
  guard !names.contains(name) else {
    raise Mistake(at, "'\{name}' is already defined")
  }
  names.push(name)
  guard self.take_symbol("=") else { return { name, usual: None, } }
  let below = self.take_symbol("-")
  self.skip_space()
  guard self.number() is Some(value) else {
    self.fail("expected a number, found \{self.found()}")
  }
  { name, usual: Some(if below { -value } else { value }), }
}

///|
/// Take the next instrument with the processes above it. `None` at the score.
fn Reader::instrument(
  self : Reader,
) -> (String, Int32, Body)? raise @mini.SourceProblem {
  let mut has_process = false
  while self.take_word("process") {
    has_process = true
    let (name, at) = self.name("a process name")
    guard !self.processes.contains(name) else {
      raise Mistake(at, "'\{name}' is already defined")
    }
    self.symbol("(")
    let names = []
    let params = self.list(() => self.param(names))
    self.processes[name] = { params, body: self.body(names, has_note=false), }
  }
  guard self.take_word("instrument") else {
    guard !has_process else {
      self.fail(
        "expected an instrument below the process, found \{self.found()}",
      )
    }
    return None
  }
  let (name, at) = self.name("an instrument name")
  Some((name, at, self.body([], has_note=true)))
}
