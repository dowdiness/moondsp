///|
/// Recursive descent parser for mini-notation.
///
/// Grammar:
///   binding  = "let" identifier "=" expr ";"
///   layers   = ( "$:"? expr )+       (each subsequent layer follows a newline)
///   expr     = chain ( "+" chain )*
///   chain    = primary ( "." method )*
///   primary  = "s(" string ")" | "note(" string ")"
///            | "stack(" expr ( "," expr )* ")" | "(" expr ")" | identifier
///   method   = "fast(" number ")" | "slow(" number ")" | "rev()" | "iter(" int ")" | "ply(" int ")"
///            | "degradeBy(" number ")"
///            | "every(" int "," callback ")"
///            | "jux(" callback ")"
/// callback = "fast(" int ")" | "slow(" int ")" | "rev" "()"?
///   string   = '"' notation '"'
///   notation = layer ( "," layer )*
///   layer    = element+
///   element  = (atom | "[" notation "]") postfix*
///   postfix  = euclid | "*" int | "/" int | "?"
///   euclid   = "(" int "," int ("," int)? ")"
///   atom     = identifier | number

///|
priv struct Parser {
  input : String
  catalog : @sound.Catalog
  mut pos : Int32
  bindings : Map[String, MiniDefinition[AuthoringValue]]
  /// Named with `let` too, for `.level`.
  shapes : Map[String, LevelShape]
  planner : ScorePlanner
  expressions : Array[ResolvedMiniExpr]
  /// The code of each chord progression, with its voicing methods.
  harmonies : Map[ExprId, MiniSpan]
  construction : Construction
  warnings : Array[SourceWarning]
  recognition : RecognitionState?
  mut last_binding_span : MiniSpan
  mut limit : Int32
}

///|
fn Parser::Parser(
  input : String,
  recognition? : RecognitionState,
  catalog~ : @sound.Catalog,
) -> Parser {
  {
    input,
    catalog,
    pos: 0,
    bindings: Map([]),
    shapes: Map([]),
    planner: { plans: 0, evaluations: 0, },
    expressions: [],
    harmonies: Map([]),
    construction: { roots: [], },
    warnings: [],
    recognition,
    last_binding_span: { start: 0, end: 0, },
    limit: input.length(),
  }
}

///|
fn Parser::at_end(self : Parser) -> Bool {
  self.pos >= self.limit
}

///|
fn Parser::at_dollar_prefix(self : Parser) -> Bool {
  self.pos + 1 < self.limit &&
  self.input[self.pos] == '$' &&
  self.input[self.pos + 1] == ':'
}

///|
/// Return the end of a complete comment. An unterminated block is left at its
/// opening delimiter so normal parsing rejects it instead of accepting a prefix.
fn mini_comment_end(input : String, start : Int32) -> Int32? {
  guard start < input.length() else { return None }
  lexmatch input[start:] {
    (re"^//[^\n]*" as tok, after=_) => Some(start + tok.length())
    (re"^/\*([^*]|\*+[^*/])*\*+/" as tok, after=_) => Some(start + tok.length())
    _ => None
  }
}

///|
/// The end of the quote or comment that starts at `start`, as the parser reads
/// them: a quote runs to the next quote, and an unterminated quote or block
/// comment to the end of the input.
fn mini_opaque_end(input : String, start : Int32) -> Int32? {
  guard start < input.length() else { return None }
  if mini_comment_end(input, start) is Some(end_) {
    return Some(end_)
  }
  lexmatch input[start:] with longest {
    (re"^\"[^\"]*\"?" as tok, after=_) => Some(start + tok.length())
    (re"^/\*", after=_) => Some(input.length())
    _ => None
  }
}

///|
/// Skip spaces and complete comments, returning whether at least one newline
/// was crossed in whitespace or comments.
fn Parser::skip_whitespace_saw_newline(self : Parser) -> Bool {
  guard !self.at_end() else { return false }
  for rest = self.input[self.pos:self.limit], saw_newline = false {
    lexmatch rest {
      (re"^[ \t\r]+", after=next) => continue next, saw_newline
      (re"^\n+", after=next) => continue next, true
      (re"^//[^\n]*", after=next) => continue next, saw_newline
      (re"^/\*([^*]|\*+[^*/])*\*+/" as block, after=next) =>
        continue next, saw_newline || block.contains("\n")
      _ => {
        self.pos = self.limit - rest.length()
        break saw_newline
      }
    }
  }
}

///|
fn Parser::skip_whitespace(self : Parser) -> Unit {
  ignore(self.skip_whitespace_saw_newline())
}

///|
/// The character here, which is not the end of the text.
fn Parser::present_char(self : Parser) -> Char {
  self.input[self.pos:].iter().head().unwrap()
}

///|
fn Parser::expect_char(self : Parser, c : Char) -> Unit raise SourceProblem {
  if self.at_end() {
    raise Mistake(self.pos, "expected '\{c}', got end of input")
  }
  let code = c.to_int().to_uint16()
  if self.input[self.pos] != code {
    raise Mistake(self.pos, "expected '\{c}', got '\{self.present_char()}'")
  }
  self.pos += 1
}

///|
fn Parser::expect_open_paren(self : Parser) -> Int32 raise SourceProblem {
  let open_at = self.pos
  self.expect_char('(')
  open_at
}

///|
fn Parser::expect_close_paren(
  self : Parser,
  open_at : Int32,
) -> Unit raise SourceProblem {
  if !self.at_end() && self.input[self.pos] == ')' {
    self.pos += 1
    return
  }
  let at = self.pos
  self.skip_whitespace()
  if self.at_end() || self.at_dollar_prefix() {
    raise Mistake(open_at, "unclosed '('")
  }
  self.pos = at
  raise Mistake(self.pos, "expected ')', got '\{self.present_char()}'")
}

///|
/// Read an identifier: [a-zA-Z_][a-zA-Z0-9_]*
fn Parser::read_ident(self : Parser) -> String {
  let start = self.pos
  while !self.at_end() {
    let c = self.input[self.pos]
    if (c >= 'a' && c <= 'z') ||
      (c >= 'A' && c <= 'Z') ||
      c == '_' ||
      (c >= '0' && c <= '9' && self.pos > start) {
      self.pos += 1
    } else {
      break
    }
  }
  self.input[start:self.pos].to_owned()
}

///|
/// Read a number (integer or float, possibly negative).
fn Parser::read_number(self : Parser) -> Double raise SourceProblem {
  guard decimal_at(self.input, self.pos, offset=0) is Some((value, end)) else {
    raise Mistake(self.pos, "expected number")
  }
  self.pos = end
  value
}

///|
/// `(value)` after a control method's name at `method_at`.
fn Parser::read_method_control_argument(
  self : Parser,
  method_at : Int32,
) -> ControlArgument raise SourceProblem {
  let open_at = self.expect_open_paren()
  let argument = self.read_control_argument(method_at)
  self.skip_whitespace()
  self.expect_close_paren(open_at)
  argument
}

///|
fn Parser::read_control_argument(
  self : Parser,
  method_at : Int32,
) -> ControlArgument raise SourceProblem {
  { value: self.read_control_value(), method_at, }
}

///|
/// A control argument: a number, a quoted Mini pattern of numbers such as
/// `"0.3 <0.6 0.9>"`, or a signal such as `sine.range(200, 4000).slow(4)`.
/// The quoted notation is read when the expression is resolved.
fn Parser::read_control_value(
  self : Parser,
) -> MiniValue[QuotedNotation] raise SourceProblem {
  self.skip_whitespace()
  let start = self.pos
  guard !self.at_end() else { raise Mistake(start, "expected a control value") }
  if self.input[self.pos] == '"' {
    let (text, at) = self.read_quoted_string_with_start()
    return Steps({ text, at, })
  }
  let name = self.read_ident()
  if name.is_empty() {
    return Number(self.read_number())
  }
  guard @score.SignalShape::parse(name) is Some(shape) else {
    let signals = @score.SignalShape::all()
      .map(@score.SignalShape::name)
      .join(", ")
    raise Mistake(
      start,
      "expected a number, a quoted pattern, or a signal (\{signals}), got '\{name}'",
    )
  }
  let mut low = 0.0
  let mut high = 1.0
  let mut rate = @pattern.TimeScale::unit()
  while true {
    let before = self.pos
    self.skip_whitespace()
    guard !self.at_end() && self.input[self.pos] == '.' else {
      self.pos = before
      break
    }
    self.pos += 1
    let method_start = self.pos
    let name = self.read_ident()
    guard (parse_vocab(name) : SignalMethod?) is Some(signal_method) else {
      let candidates = SignalMethod::all().map(SignalMethod::name)
      let hint = method_hint(name, candidates).unwrap_or_else(() => {
        "use " + or_list(candidates)
      })
      raise Mistake(method_start, "unknown signal method '\{name}'; \{hint}")
    }
    match signal_method {
      Range => {
        let open_at = self.expect_open_paren()
        self.skip_whitespace()
        let from = self.read_number()
        self.skip_whitespace()
        self.expect_char(',')
        self.skip_whitespace()
        let to = self.read_number()
        self.skip_whitespace()
        self.expect_close_paren(open_at)
        // Interpolation needs a finite width, here and when it plays.
        fn check_width(from : Double, to : Double) -> Unit raise SourceProblem {
          let width = to - from
          guard !width.is_nan() && !width.is_inf() else {
            raise Mistake(method_start, "range() is too wide")
          }
        }

        check_width(from, to)
        // Ranges compose: the new range maps the current one.
        low = @control.interpolate(from, to, low)
        high = @control.interpolate(from, to, high)
        check_width(low, high)
      }
      Fast => {
        let factor = self.read_positive_factor(
          method_start,
          signal_method.name(),
        )
        guard rate.checked_times(factor) is Some(next_rate) else {
          raise Mistake(method_start, "signal rate overflow")
        }
        rate = next_rate
      }
      Slow => {
        let factor = self
          .read_positive_factor(method_start, signal_method.name())
          .inverse()
        guard rate.checked_times(factor) is Some(next_rate) else {
          raise Mistake(method_start, "signal rate overflow")
        }
        rate = next_rate
      }
    }
  }
  let span : MiniSpan = { start, end: self.pos, }
  // A signal has its own source identity, as an atom does, so playback can
  // report its values against the draft by exact identity.
  if self.recognition is Some(rec) {
    rec.atoms.push({ kind: "signal", span, })
  }
  Signal({ shape, low, high, rate, span: Some(span), })
}

///|
/// The decimal number written at `start`, such as `60`, `-1` or `.5`, and the
/// offset after it; `None` when none is written there. `offset` is where
/// `input` starts in the whole source.
fn decimal_at(
  input : String,
  start : Int32,
  offset~ : Int32,
) -> (Double, Int32)? raise SourceProblem {
  let digits_end = at => {
    for i = at; i < input.length() && input[i] >= '0' && input[i] <= '9'; {
      continue i + 1
    } nobreak {
      i
    }
  }
  let whole = if start < input.length() && input[start] == '-' {
    start + 1
  } else {
    start
  }
  let whole_end = digits_end(whole)
  let (end, digits) = if whole_end < input.length() && input[whole_end] == '.' {
    let end = digits_end(whole_end + 1)
    (end, end - whole - 1)
  } else {
    (whole_end, whole_end - whole)
  }
  guard digits > 0 else { return None }
  let value = @string.parse_double(input[start:end]) catch {
    _ => raise Mistake(offset + start, "number is too large")
  }
  Some((value, end))
}

///|
/// The integer written in `input[start:end_]`, an optional `-` and then
/// digits, or `None` when it does not fit in 32 bits.
fn parse_int32(input : String, start : Int32, end_ : Int32) -> Int32? {
  let negative = start < end_ && input[start] == '-'
  let digits_start = if negative { start + 1 } else { start }
  let limit = if negative { 2147483648L } else { 2147483647L }
  let mut value = 0L
  for index in digits_start..<end_ {
    value = value * 10L + (input[index].to_int() - '0'.to_int()).to_int64()
    // Checked at every digit, so `value` cannot overflow either.
    guard value <= limit else { return None }
  }
  Some((if negative { -value } else { value }).to_int())
}

///|
/// Convert the parser's plain decimal syntax to exact musical time.
fn parse_decimal_rational(
  input : String,
  start : Int32,
  end_ : Int32,
  error_position : Int32,
) -> @time.Rational raise SourceProblem {
  let negative = input[start] == '-'
  let digits_start = if negative { start + 1 } else { start }
  let mut point = end_
  for index in digits_start..<end_ {
    if input[index] == '.' {
      point = index
      break
    }
  }
  let mut whole = 0L
  for index in digits_start..<point {
    let digit = (input[index].to_int() - '0'.to_int()).to_int64()
    guard whole <= (9223372036854775807L - digit) / 10L else {
      raise Mistake(
        error_position, "decimal factor exceeds exact rational range",
      )
    }
    whole = whole * 10L + digit
  }
  let mut fractional_end = end_
  while fractional_end > point + 1 && input[fractional_end - 1] == '0' {
    fractional_end -= 1
  }
  let fractional_digits = if point < end_ {
    fractional_end - point - 1
  } else {
    0
  }
  guard fractional_digits <= 18 else {
    raise Mistake(
      error_position, "exact decimal factors support at most 18 fractional digits",
    )
  }
  let mut denominator = 1L
  let mut fractional = 0L
  for index in (point + 1)..<fractional_end {
    denominator *= 10L
    fractional = fractional * 10L +
      (input[index].to_int() - '0'.to_int()).to_int64()
  }
  guard whole <= (9223372036854775807L - fractional) / denominator else {
    raise Mistake(error_position, "decimal factor exceeds exact rational range")
  }
  let numerator = whole * denominator + fractional
  @time.Rational(if negative { -numerator } else { numerator }, denominator)
}

///|
/// Read the quoted string contents between double quotes.
fn Parser::read_quoted_string(self : Parser) -> String raise SourceProblem {
  self.expect_char('"')
  let start = self.pos
  while !self.at_end() && self.input[self.pos] != '"' {
    self.pos += 1
  }
  let content = self.input[start:self.pos].to_owned()
  self.expect_char('"')
  content
}

///|
/// Reject silent integer truncation. `every(2.5, ...)` and
/// `every(2, fast(1.9))` should raise rather than round to 2/1.
fn require_integer(
  value : Double,
  method_start : Int32,
  label : String,
) -> Int32 raise SourceProblem {
  let n = value.to_int()
  if value != n.to_double() {
    raise Mistake(method_start, "\{label} requires an integer, got \{value}")
  }
  n
}

///|
/// Consume a declaration header. Bindings are immutable and ordered, so no
/// unresolved or cyclic dependency can enter the lowered pattern.
fn Parser::read_binding_name(self : Parser) -> String? raise SourceProblem {
  self.skip_whitespace()
  let start = self.pos
  if self.read_ident() != "let" {
    self.pos = start
    return None
  }
  self.skip_whitespace()
  let name_start = self.pos
  let name = self.read_ident()
  guard !name.is_empty() else {
    raise Mistake(name_start, "expected pattern name")
  }
  if is_reserved_name(name) {
    raise Mistake(name_start, "reserved pattern name '\{name}'")
  }
  if self.bindings.contains(name) || self.shapes.contains(name) {
    raise Mistake(name_start, "duplicate pattern '\{name}'")
  }
  self.skip_whitespace()
  self.expect_char('=')
  self.last_binding_span = {
    start: name_start,
    end: name_start + name.length(),
  }
  Some(name)
}

///|
fn Parser::parse_bindings(self : Parser) -> Unit raise SourceProblem {
  while true {
    self.skip_whitespace()
    guard self.read_binding_name() is Some(name) else { break }
    self.skip_whitespace()
    if self.at_shape() {
      let shape = self.read_shape()
      self.skip_whitespace()
      self.expect_char(';')
      self.shapes[name] = shape
      continue
    }
    // Resolve before checking the terminator to preserve diagnostic precedence.
    let expr = self.parse_syntax_expr()
    let body = self.resolve_value(expr)
    let name_span = self.last_binding_span
    self.skip_whitespace()
    self.expect_char(';')
    self.bindings[name] = { body, name_span, }
  }
}

///|
/// `(n)` after a method named `name`: a finite positive decimal, exactly.
fn Parser::read_positive_factor(
  self : Parser,
  method_start : Int32,
  name : String,
) -> @pattern.TimeScale raise SourceProblem {
  let open_at = self.expect_open_paren()
  self.skip_whitespace()
  let value_start = self.pos
  let value = self.read_number()
  let value_end = self.pos
  self.skip_whitespace()
  self.expect_close_paren(open_at)
  guard value > 0.0 else {
    raise Mistake(
      method_start,
      "\{name}() requires a finite positive number, got \{value}",
    )
  }
  let factor = parse_decimal_rational(
    self.input,
    value_start,
    value_end,
    method_start,
  )
  TimeScale(factor) catch {
    _ =>
      raise Mistake(
        method_start,
        "\{name}() requires a representable positive factor",
      )
  }
}

///|
/// A signed rational value: either a decimal (`0.125`, `-0.5`) or an exact
/// fraction (`1/8`, `-1/3`). Does not consume `//` line comments.
fn Parser::read_rational_value(
  self : Parser,
  method_start : Int32,
  name : String,
) -> @time.Rational raise SourceProblem {
  self.skip_whitespace()
  let value_start = self.pos
  ignore(self.read_number())
  let value_end = self.pos
  let lhs = parse_decimal_rational(
    self.input,
    value_start,
    value_end,
    method_start,
  )
  self.skip_whitespace()
  if !self.at_end() &&
    self.input[self.pos] == '/' &&
    !(self.pos + 1 < self.input.length() && self.input[self.pos + 1] == '/') {
    self.pos += 1
    self.skip_whitespace()
    let den_start = self.pos
    ignore(self.read_number())
    let den_end = self.pos
    let rhs = parse_decimal_rational(
      self.input,
      den_start,
      den_end,
      method_start,
    )
    guard !rhs.is_zero() else {
      raise Mistake(method_start, "\{name}() division by zero")
    }
    lhs.div_checked(rhs) catch {
      _ =>
        raise Mistake(
          method_start,
          "\{name}() offset exceeds exact rational range",
        )
    }
  } else {
    lhs
  }
}

///|
/// `(offset)` after a shift method named `name`: a signed rational offset.
fn Parser::read_rational_offset(
  self : Parser,
  method_start : Int32,
  name : String,
) -> @time.Rational raise SourceProblem {
  let open_at = self.expect_open_paren()
  let value = self.read_rational_value(method_start, name)
  self.skip_whitespace()
  self.expect_close_paren(open_at)
  value
}

///|
/// Raise unless only whitespace is left.
fn Parser::expect_end(self : Parser) -> Unit raise SourceProblem {
  self.skip_whitespace()
  guard self.at_end() else { raise Mistake(self.pos, "trailing input") }
}

///|
fn Parser::read_quoted_string_with_start(
  self : Parser,
) -> (String, Int32) raise SourceProblem {
  self.expect_char('"')
  let start = self.pos
  while !self.at_end() && self.input[self.pos] != '"' {
    self.pos += 1
  }
  let content = self.input[start:self.pos].to_owned()
  self.expect_char('"')
  (content, start)
}
