///|
priv struct Definition {
  name : String
  at : Int32
  body : DefinitionBody
}

///|
priv enum DefinitionBody {
  Instrument(Body)
  /// A calculation with a name. Each written call is a separate one.
  Process(Array[Param], Body)
}

///|
priv struct Param {
  name : String
  /// Its value when a call gives none.
  usual : Double?
}

///|
priv struct Body {
  lets : Array[(String, Int32, Expr)]
  output : Expr
}

///|
priv struct Expr {
  kind : ExprKind
  at : Int32
}

///|
priv enum ExprKind {
  Number(Double)
  Name(String)
  Note(NoteValue)
  Call(String, Array[Arg])
  Apply(Op, Expr, Expr)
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
/// Reading recurses into brackets, and a stack has an end.
const MAX_NESTING : Int32 = 128

///|
priv struct Reader {
  text : String
  mut at : Int32
  mut nesting : Int32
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
  let mut left = self.product()
  for ;; {
    let op = if self.take_symbol("+") {
      Add
    } else if self.take_symbol("-") {
      Subtract
    } else {
      break left
    }
    left = { kind: Apply(op, left, self.product()), at: left.at, }
  }
}

///|
fn Reader::product(self : Reader) -> Expr raise @mini.SourceProblem {
  let mut left = self.atom()
  for ;; {
    let op = if self.take_symbol("*") {
      Multiply
    } else if self.take_symbol("/") {
      Divide
    } else {
      break left
    }
    left = { kind: Apply(op, left, self.atom()), at: left.at, }
  }
}

///|
fn Reader::atom(self : Reader) -> Expr raise @mini.SourceProblem {
  self.skip_space()
  guard self.nesting < MAX_NESTING else {
    self.fail("brackets are nested deeper than \{MAX_NESTING}")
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
    return { kind: Apply(Multiply, below, self.atom()), at, }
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
    return { kind: Note(self.note_value()), at, }
  }
  guard self.take_symbol("(") else { return { kind: Name(word), at, } }
  { kind: Call(word, self.list(() => self.arg())), at, }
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
/// `{ let a = ...; output ...; }`
fn Reader::body(self : Reader) -> Body raise @mini.SourceProblem {
  self.symbol("{")
  let lets = []
  while self.take_word("let") {
    let (name, at) = self.name("a name")
    self.symbol("=")
    lets.push((name, at, self.expr()))
    self.symbol(";")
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
fn Reader::param(self : Reader) -> Param raise @mini.SourceProblem {
  let (name, _) = self.name("a param name")
  guard self.take_symbol("=") else { return { name, usual: None, } }
  let below = self.take_symbol("-")
  self.skip_space()
  guard self.number() is Some(value) else {
    self.fail("expected a number, found \{self.found()}")
  }
  { name, usual: Some(if below { -value } else { value }), }
}

///|
fn Reader::definition(self : Reader) -> Definition? raise @mini.SourceProblem {
  if self.take_word("instrument") {
    let (name, at) = self.name("an instrument name")
    Some({ name, at, body: Instrument(self.body()), })
  } else if self.take_word("process") {
    let (name, at) = self.name("a process name")
    self.symbol("(")
    let params : Array[Param] = self.list(() => self.param())
    for i, param in params {
      guard params[:i].iter().all(before => before.name != param.name) else {
        raise Mistake(at, "'\{name}' has two params called '\{param.name}'")
      }
    }
    Some({ name, at, body: Process(params, self.body()), })
  } else {
    None
  }
}
