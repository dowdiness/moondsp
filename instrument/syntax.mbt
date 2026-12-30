///|
/// What a sound does with its inputs. Every name in it has been found, so what
/// is left to go wrong is what the numbers are.
priv struct Body {
  lets : Array[Expr]
  output : Expr
  /// Whether it uses `self`.
  hears_itself : Bool
}

///|
/// A calculation with a name. Each written call is a separate one.
priv struct Sound {
  name : String
  at : Int32
  inputs : Array[Input]
  body : Body
}

///|
priv struct Input {
  name : String
  /// What it is when nothing is given: a number or a shape, which can read the
  /// inputs before it.
  usual : Expr?
}

///|
/// What the sound gives in which it is written.
const SELF : String = "self"

///|
/// The input that stands before the dot.
const SIGNAL : String = "signal"

///|
priv struct Expr {
  kind : ExprKind
  at : Int32
}

///|
priv enum ExprKind {
  Number(Double)
  /// An input of the body, or after them `self` and then one of its `let`s.
  Local(Int32)
  /// A value for each input, `None` for what it has by itself. A sound can only
  /// call one above it, so none can reach itself.
  Call(Sound, Array[Expr?])
  Ready(Ready, Array[Expr?])
  Shape(ShapeText)
  /// Taken from left to right.
  Chain(Expr, Array[(Op, Expr)])
}

///|
/// `attack(0.01).release(0.2)`: the parts that are written.
priv struct ShapeText {
  mut attack : Expr?
  mut hold : Expr?
  mut decay : Expr?
  mut sustain : Expr?
  mut release : Expr?
}

///|
priv enum Op {
  Add
  Subtract
  Multiply
  Divide
}

///|
/// A stack has an end, and the one of a browser is short.
const MAX_NESTING : Int32 = 128

///|
priv struct Reader {
  text : String
  mut at : Int32
  mut nesting : Int32
  /// The sounds above this position.
  sounds : Map[String, Sound]
  /// The inputs, `self` and the `let`s of the body being read.
  mut names : Map[String, Int32]
  mut hears_itself : Bool
}

///|
fn Reader::Reader(text : String) -> Reader {
  {
    text,
    at: 0,
    nesting: 0,
    sounds: Map([]),
    names: Map([]),
    hears_itself: false,
  }
}

///|
fn[T] Reader::fail(self : Reader, message : String) -> T raise Mistake {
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
/// The word at the current position, without taking it. Empty when there is none.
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
/// What stands at the current position, to show it to the author.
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
fn Reader::symbol(self : Reader, symbol : String) -> Unit raise Mistake {
  guard self.take_symbol(symbol) else {
    self.fail("expected '\{symbol}', found \{self.found()}")
  }
}

///|
/// Words with a meaning of their own. Nothing else can be called one of them.
fn is_reserved(word : String) -> Bool {
  word is ("sound" | "let" | "output" | SELF | "ago") || is_shape_part(word)
}

///|
fn is_shape_part(word : String) -> Bool {
  word is ("attack" | "hold" | "decay" | "sustain" | "release")
}

///|
fn Reader::name(
  self : Reader,
  wanted : String,
) -> (String, Int32) raise Mistake {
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
fn Reader::expr(self : Reader) -> Expr raise Mistake {
  self.chain(() => self.product(), "+", Add, "-", Subtract)
}

///|
fn Reader::product(self : Reader) -> Expr raise Mistake {
  self.chain(() => self.dotted(), "*", Multiply, "/", Divide)
}

///|
fn Reader::chain(
  self : Reader,
  item : () -> Expr raise Mistake,
  one : String,
  first : Op,
  other : String,
  second : Op,
) -> Expr raise Mistake {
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
/// `item` one level deeper.
fn Reader::nested(
  self : Reader,
  item : () -> Expr raise Mistake,
) -> Expr raise Mistake {
  self.skip_space()
  guard self.nesting < MAX_NESTING else {
    self.fail("this is nested deeper than \{MAX_NESTING}")
  }
  self.nesting += 1
  let value = item()
  self.nesting -= 1
  value
}

///|
fn Reader::atom(self : Reader) -> Expr raise Mistake {
  let at = self.at
  if self.take_symbol("(") {
    let inner = self.expr()
    self.symbol(")")
    return inner
  }
  if self.take_symbol("-") {
    let below : Expr = { kind: Number(-1.0), at, }
    return { kind: Chain(below, [(Multiply, self.dotted())]), at, }
  }
  if self.number() is Some(value) {
    return { kind: Number(value), at, }
  }
  let word = self.word()
  if is_shape_part(word) {
    return { kind: Shape(self.shape()), at, }
  }
  if word == SELF {
    return self.itself()
  }
  guard word != "" && !is_reserved(word) else {
    self.fail("expected a value, found \{self.found()}")
  }
  self.at += word.length()
  if !self.take_symbol("(") {
    guard self.names.get(word) is Some(index) else {
      raise Mistake(at, "there is no value '\{word}' above this line")
    }
    return { kind: Local(index), at, }
  }
  self.call(word, at, None)
}

///|
/// `self`, which has a value only in the past: it takes part in its own making.
fn Reader::itself(self : Reader) -> Expr raise Mistake {
  let at = self.at
  guard self.names.get(SELF) is Some(index) else {
    raise Mistake(at, "'self' is what a sound gives; it has none here")
  }
  self.at += SELF.length()
  let end = self.at
  guard self.take_symbol(".") && self.word() == "ago" else {
    raise Mistake(at, "say when: self.ago(seconds)")
  }
  self.at = end
  self.hears_itself = true
  { kind: Local(index), at, }
}

///|
/// A value and what is done to it: `saw(pitch).lpf(2000)`.
fn Reader::dotted(self : Reader) -> Expr raise Mistake {
  let mut value = self.nested(() => self.atom())
  while self.take_symbol(".") {
    let word = self.word()
    let at = self.at
    guard word != "" && (!is_reserved(word) || word == "ago") else {
      self.fail("expected the name of a sound, found \{self.found()}")
    }
    self.at += word.length()
    self.symbol("(")
    let before = value
    value = self.nested(() => self.call(word, at, Some(before)))
  }
  value
}

///|
/// The rest of a call of the sound `name`, after its `(`.
fn Reader::call(
  self : Reader,
  name : String,
  at : Int32,
  before : Expr?,
) -> Expr raise Mistake {
  if self.sounds.get(name) is Some(sound) {
    let args = self.list(() => self.arg())
    { kind: Call(sound, given(name, sound.inputs, before, args, at~)), at, }
  } else if ready(name) is Some(ready) {
    let args = self.list(() => self.arg())
    { kind: Ready(ready, given(name, ready.inputs, before, args, at~)), at, }
  } else {
    raise Mistake(at, "there is no sound '\{name}' above this line")
  }
}

///|
/// One value, which has no name before it, as in Mini.
fn Reader::arg(self : Reader) -> Expr raise Mistake {
  let word = self.word()
  let at = self.at
  self.at += word.length()
  guard word == "" || !self.take_symbol(":") else {
    raise Mistake(
      at, "values have no names here; write them in the order of the inputs",
    )
  }
  self.at = at
  self.expr()
}

///|
/// `attack(0.01).release(0.2)`, each part once.
fn Reader::shape(self : Reader) -> ShapeText raise Mistake {
  let shape = ShapeText::{
    attack: None,
    hold: None,
    decay: None,
    sustain: None,
    release: None,
  }
  for ;; {
    let part = self.word()
    let at = self.at
    self.at += part.length()
    self.symbol("(")
    let values = self.list(() => self.arg())
    guard values is [value] else {
      raise Mistake(at, "'\{part}' takes one number")
    }
    let before = match part {
      "attack" => {
        let before = shape.attack
        shape.attack = Some(value)
        before
      }
      "hold" => {
        let before = shape.hold
        shape.hold = Some(value)
        before
      }
      "decay" => {
        let before = shape.decay
        shape.decay = Some(value)
        before
      }
      "sustain" => {
        let before = shape.sustain
        shape.sustain = Some(value)
        before
      }
      _ => {
        let before = shape.release
        shape.release = Some(value)
        before
      }
    }
    guard before is None else { raise Mistake(at, "'\{part}' is given twice") }
    let end = self.at
    if !(self.take_symbol(".") && is_shape_part(self.word())) {
      self.at = end
      break shape
    }
  }
}

///|
/// A value for each input: the one before the dot, then those in brackets, and
/// `None` for what an input has by itself.
fn given(
  name : String,
  inputs : Array[Input],
  before : Expr?,
  args : Array[Expr],
  at~ : Int32,
) -> Array[Expr?] raise Mistake {
  let in_brackets = inputs.filter(input => input.name != SIGNAL)
  let names = in_brackets.map(input => input.name).join(", ")
  let is_after_dot = in_brackets.length() < inputs.length()
  guard before is None || is_after_dot else {
    raise Mistake(
      at,
      "'\{name}' does not work on a sound: it has no 'signal'; write \{name}(\{names})",
    )
  }
  guard before is Some(_) || !is_after_dot else {
    raise Mistake(
      at,
      "'\{name}' works on a sound, which is written before it: x.\{name}(\{names})",
    )
  }
  guard args.length() <= in_brackets.length() else {
    raise Mistake(
      args[in_brackets.length()].at,
      "'\{name}' takes no more than \{in_brackets.length()} values",
    )
  }
  let mut next = 0
  [
    for input in inputs => {
      if input.name == SIGNAL {
        before
      } else {
        next += 1
        let value = args.get(next - 1)
        guard value is Some(_) || input.usual is Some(_) else {
          raise Mistake(at, "'\{name}' needs '\{input.name}'")
        }
        value
      }
    }
  ]
}

///|
/// The rest of `(a, b)`.
fn[T] Reader::list(
  self : Reader,
  item : () -> T raise Mistake,
) -> Array[T] raise Mistake {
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
/// A time is in seconds and a pitch in hertz, as in Mini.
fn Reader::number(self : Reader) -> Double? raise Mistake {
  lexmatch self.text[self.at:] {
    (re"^([0-9]+(\.[0-9]+)?|\.[0-9]+)" as digits, after=rest) => {
      let number = @string.parse_double(digits) catch {
        _ => self.fail("this number is too large")
      }
      lexmatch rest {
        (re"^[A-Za-z_]+" as unit, after=_) =>
          self.fail(
            "write '\{digits}\{unit}' as a plain number; a time is in seconds and a pitch in hertz",
          )
        _ => ()
      }
      guard fits(number) else { self.fail("this number is too large") }
      self.at += digits.length()
      if !digits.contains(".") && rest is ['.', ..] {
        let dot = self.at
        self.at += 1
        // The dot of `1.` is not the one of `1.gain(2)`.
        self.at = if self.word().is_empty() { dot + 1 } else { dot }
      }
      Some(number)
    }
    _ => None
  }
}

///|
/// `{ let a = ...; output ...; }`, which can read the names above it.
fn Reader::body(self : Reader) -> Body raise Mistake {
  self.symbol("{")
  self.names[SELF] = self.names.length()
  self.hears_itself = false
  let lets = []
  while self.take_word("let") {
    let (name, at) = self.name("a name")
    guard !self.names.contains(name) else {
      raise Mistake(at, "'\{name}' is already defined")
    }
    self.symbol("=")
    lets.push(self.expr())
    self.symbol(";")
    self.names[name] = self.names.length()
  }
  guard self.take_word("output") else {
    self.fail("expected 'let' or 'output', found \{self.found()}")
  }
  let output = self.expr()
  self.symbol(";")
  self.symbol("}")
  { lets, output, hears_itself: self.hears_itself, }
}

///|
fn Reader::input(self : Reader) -> Input raise Mistake {
  let (name, at) = self.name("the name of an input")
  guard !self.names.contains(name) else {
    raise Mistake(at, "'\{name}' is already defined")
  }
  guard name != "s" else {
    raise Mistake(
      at, "'s' chooses the sound of a note in a score; choose another name",
    )
  }
  let index = self.names.length()
  guard self.take_symbol("=") else {
    self.names[name] = index
    return { name, usual: None, }
  }
  let word = self.word()
  let at = self.at
  let kind : ExprKind = if is_shape_part(word) {
    Shape(self.shape())
  } else {
    let below = self.take_symbol("-")
    self.skip_space()
    guard self.number() is Some(value) else {
      self.fail("expected a number or a shape, found \{self.found()}")
    }
    Number(if below { -value } else { value })
  }
  self.names[name] = index
  { name, usual: Some({ kind, at, }), }
}

///|
/// The rest is a score, unless it has braces. Then something stands above a sound that is
/// none, which may be the first letter of a new one.
fn Reader::score(self : Reader) -> Unit raise Mistake {
  for rest = self.text[self.at:] {
    lexmatch rest {
      (re"^(//[^\n]*|/\*([^*]|\*+[^*/])*\*+/|[\"][^\"]*[\"])", after=next) =>
        continue next
      // The score says that they do not end.
      (re"^(/\*|[\"])", after=_) => break
      (re"^[^{]", after=next) => continue next
      (re"^[{]", after=_) =>
        raise Mistake(
          self.text.length() - rest.length(),
          "'{' belongs to a sound, as in 'sound name(pitch) { ... }', and all sounds stand above the score",
        )
      _ => break
    }
  }
}

///|
/// Take the next sound. `None` at the score, which can have a name `sound` but
/// not two words in a row.
fn Reader::sound(self : Reader) -> Sound? raise Mistake {
  let start = self.at
  guard self.take_word("sound") else { return None }
  guard self.word() != "" else {
    self.at = start
    return None
  }
  let (name, at) = self.name("the name of a sound")
  guard !self.sounds.contains(name) else {
    raise Mistake(at, "'\{name}' is already defined")
  }
  self.symbol("(")
  self.names = Map([])
  let inputs = self.list(() => self.input())
  let sound = { name, at, inputs, body: self.body(), }
  self.sounds[name] = sound
  Some(sound)
}
