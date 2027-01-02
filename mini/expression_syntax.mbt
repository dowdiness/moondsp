///|
/// Shared expression syntax. This representation contains data and source spans,
/// never runtime closures or compiled documents.
#valtype
priv struct MiniSpan {
  start : Int32
  end : Int32
}

///|
fn MiniSpan::contains(self : MiniSpan, other : MiniSpan) -> Bool {
  self.start <= other.start && other.end <= self.end
}

///|
/// The kind of a quoted pattern literal such as `s("bd sd")`.
priv enum MiniLiteral {
  Sound
  Note
  Chord
}

///|
fn signal_shape_description(shape : @score.SignalShape) -> String {
  match shape {
    Ramp => "rises from 0 to 1 in the first cycle, then stays at 1"
    Sine => "waves between 0 and 1 once a cycle, from the middle"
    Cosine => "waves between 0 and 1 once a cycle, from the top"
    Saw => "rises from 0 to 1 in each cycle"
    InverseSaw => "falls from 1 to 0 in each cycle"
    Triangle => "rises from 0 to 1 and falls back in each cycle"
    Square => "is 0 in the first half of each cycle and 1 in the second"
  }
}

///|
/// `shape(t × rate)` interpolated from `low` to `high`, whose difference is
/// finite. Only an authored signal has a span.
priv struct MiniSignal {
  shape : @score.SignalShape
  low : Double
  high : Double
  rate : @pattern.TimeScale
  span : MiniSpan?
}

///|
/// A control argument: one value, quoted notation of numbers, or a
/// continuous signal. `S` is the notation as written, or as read.
priv enum MiniValue[S] {
  Number(Double)
  Steps(S)
  Signal(MiniSignal)
}

///|
/// A control argument as written in a method call such as `.room("0.2 0.4")`.
priv struct ControlArgument {
  value : MiniValue[QuotedNotation]
  /// Where a value outside the control's domain is marked: the method name.
  method_at : Int32
}

///|
/// A transform as written, before resolving its arguments and branches.
priv enum MiniTransform {
  Fast(@pattern.TimeScale)
  Slow(@pattern.TimeScale)
  Shift(@time.Rational)
  Rev
  Iter(@time.CycleCount)
  LoopCycle(@time.CycleLoop)
  Scramble(@pattern.Scramble)
  Ply(@pattern.PlyCount)
  Transpose(Int32, at~ : Int32)
  Degrade(@pattern.Probability)
  /// The method, and what each of its arguments sets.
  Controls(TransformMethod, Array[(@control.Control, ControlArgument)])
  NamedControl(String, Int32, ControlArgument)
  /// The first where a sound of the text has an input of that name, and the
  /// method of Mini elsewhere, or why it cannot be that.
  InputOr(String, Int32, MiniTransform, Result[MiniTransform, SourceProblem])
  Slice(Int32, QuotedNotation)
  Struct(QuotedNotation)
  LoopAt(@pattern.TimeScale)
  Every(@time.CycleCount, Array[MiniTransform])
  Jux(Array[MiniTransform])
  Off(@time.Rational, Array[MiniTransform])
  Superimpose(Array[MiniTransform])
  /// A sound of the text that works on all that stands before it.
  Effect(EffectCall[WrittenValue])
}

///|
/// The quoted content of a notation, as written.
priv struct QuotedNotation {
  text : String
  /// Whole-source position of the content's first code unit.
  at : Int32
}

///|
priv struct MiniExpr {
  span : MiniSpan
  node : MiniExprNode
}

///|
/// A voicing constraint or voice-leading policy that keeps a chord progression
/// in `Harmony` state.
priv enum VoicingConstraintOp {
  Range(@harmony.PitchRange)
  Spacing(@harmony.Spacing)
  Top(@harmony.TopConstraint)
  Bass(@harmony.BassConstraint)
  Rootless
  VoiceLead(@harmony.VoiceLeadingMode)
}

///|
/// A terminal projection that derives a playable note pattern from a chord
/// progression.
priv enum HarmonyProjectionOp {
  Arp(QuotedNotation?)
  Bassline(@harmony.PitchRange?)
}

///|
/// Either a voicing constraint or a terminal projection on a chord progression.
priv enum MiniChordOp {
  Constraint(VoicingConstraintOp)
  Project(HarmonyProjectionOp)
}

///|
fn MiniChordOp::called(self : MiniChordOp) -> ChordMethod {
  match self {
    Constraint(Range(_)) => Range
    Constraint(Spacing(_)) => Spacing
    Constraint(Top(_)) => Top
    Constraint(Bass(_)) => Bass
    Constraint(Rootless) => Rootless
    Constraint(VoiceLead(_)) => VoiceLead
    Project(Arp(_)) => Arp
    Project(Bassline(_)) => Bassline
  }
}

///|
priv enum MiniExprNode {
  /// A quoted pattern literal such as `note("c4 e4")`. Its notation is a
  /// language of its own, read when the expression is resolved, so a mistake
  /// in it does not hide the rest of the expression from source recognition.
  Literal(MiniLiteral, QuotedNotation)
  /// `silence()`
  Silence
  Stack(Array[MiniExpr])
  /// `cat(a, 3, b)`: each with the cycles that its turn lasts.
  Cat(Array[(MiniExpr, @time.CycleCount)])
  Reference(String)
  /// A method, with the place of its dot.
  Apply(MiniExpr, MiniTransform, dot~ : Int32)
  /// With `input`, where a sound of the text has an input of that name, which it
  /// sets on everything but a chord.
  ChordOp(
    MiniExpr,
    Result[MiniChordOp, SourceProblem],
    Int32,
    input~ : (String, MiniTransform)?,
    dot~ : Int32,
  )
  /// `.s("bass pad")`: the instrument each note plays.
  Instruments(MiniExpr, QuotedNotation, dot~ : Int32)
}

///|
fn Parser::parse_syntax_expr(
  self : Parser,
  depth~ : Int32 = 0,
) -> MiniExpr raise SourceProblem {
  guard depth < SYNTAX_NESTING_LIMIT else {
    raise OverLimit(Song(Nesting(limit=SYNTAX_NESTING_LIMIT)))
  }
  let start = self.pos
  let first = self.parse_syntax_chain(depth)
  let operands = [first]
  while true {
    let before_ws = self.pos
    self.skip_whitespace()
    if self.at_end() || self.input[self.pos] != '+' {
      self.pos = before_ws
      break
    }
    self.pos += 1
    self.skip_whitespace()
    guard !self.at_end() else {
      raise Mistake(self.pos, "expected an expression after '+'")
    }
    match self.input[self.pos] {
      '+' | ')' | ',' | ';' =>
        raise Mistake(self.pos, "expected an expression after '+'")
      _ => ()
    }
    operands.push(self.parse_syntax_chain(depth))
  }
  if operands.length() == 1 {
    first
  } else {
    let end = operands[operands.length() - 1].span.end
    { span: { start, end, }, node: Stack(operands), }
  }
}

///|
/// Parse one primary and its left-to-right transform chain.
fn Parser::parse_syntax_chain(
  self : Parser,
  depth : Int32,
) -> MiniExpr raise SourceProblem {
  self.skip_whitespace()
  let start = self.pos
  let mut expr = self.parse_syntax_primary(depth)
  let mut chain_depth = depth
  while true {
    let before_ws = self.pos
    self.skip_whitespace()
    if self.at_end() || self.input[self.pos] != '.' {
      self.pos = before_ws
      break
    }
    let dot = self.pos
    self.pos += 1
    self.skip_whitespace()
    chain_depth += 1
    guard chain_depth < SYNTAX_NESTING_LIMIT else {
      raise OverLimit(Song(Nesting(limit=SYNTAX_NESTING_LIMIT)))
    }
    let node = self.parse_method(expr, dot, chain_depth)
    expr = { span: { start, end: self.pos, }, node, }
  }
  expr
}

///|
/// Parentheses group an expression without introducing a runtime or document
/// node. Returning the inner expression also keeps reference spans anchored
/// at the name inside the parentheses.
fn Parser::parse_syntax_primary(
  self : Parser,
  depth : Int32,
) -> MiniExpr raise SourceProblem {
  guard !self.at_end() else {
    raise Mistake(self.pos, "unexpected end of input")
  }
  let start = self.pos
  if self.input[self.pos] == '(' {
    let open_at = self.pos
    self.mark_recognized_pattern()
    self.pos += 1
    self.skip_whitespace()
    let inner = self.parse_syntax_expr(depth=depth + 1)
    self.skip_whitespace()
    self.expect_close_paren(open_at)
    return inner
  }
  match (self.read_call() : PatternCall?) {
    None => {
      let name = self.read_ident()
      guard !name.is_empty() else {
        let expected = PatternCall::all().map(call => "'\{call.opening()}'")
        expected.push("'('")
        raise Mistake(self.pos, "expected \{or_list(expected)}")
      }
      if self.recognition is Some(rec) {
        rec.recognized_pattern = true
        rec.references.push({
          name,
          span: { start, end: self.pos, },
          opaque_scope: rec.scope_opaque,
        })
      }
      { span: { start, end: self.pos, }, node: Reference(name), }
    }
    Some(Stack) => {
      let open_at = self.pos - 1
      self.mark_recognized_pattern()
      self.skip_whitespace()
      guard !self.at_end() && self.input[self.pos] != ')' else {
        raise Mistake(start, "stack() requires at least one argument")
      }
      let args = [self.parse_syntax_expr(depth=depth + 1)]
      self.skip_whitespace()
      while !self.at_end() && self.input[self.pos] == ',' {
        self.pos += 1
        args.push(self.parse_syntax_expr(depth=depth + 1))
        self.skip_whitespace()
      }
      self.expect_close_paren(open_at)
      { span: { start, end: self.pos, }, node: Stack(args), }
    }
    Some(Cat) => {
      let open_at = self.pos - 1
      self.mark_recognized_pattern()
      self.skip_whitespace()
      guard !self.at_end() && self.input[self.pos] != ')' else {
        raise Mistake(start, "cat() requires at least one pattern")
      }
      let parts = [self.parse_part_of_cat(CAT_CYCLES_LIMIT, depth)]
      let mut left = CAT_CYCLES_LIMIT - parts[0].1.count
      self.skip_whitespace()
      while !self.at_end() && self.input[self.pos] == ',' {
        self.pos += 1
        let part = self.parse_part_of_cat(left, depth)
        left -= part.1.count
        parts.push(part)
        self.skip_whitespace()
      }
      self.expect_close_paren(open_at)
      { span: { start, end: self.pos, }, node: Cat(parts), }
    }
    Some(Silence) => {
      let open_at = self.pos - 1
      self.expect_close_paren(open_at)
      self.mark_recognized_pattern()
      { span: { start, end: self.pos, }, node: Silence, }
    }
    Some(Literal(literal)) => {
      let open_at = self.pos - 1
      self.mark_recognized_pattern()
      let (text, at) = self.read_quoted_string_with_start()
      let notation = { text, at, }
      if self.recognition is Some(rec) {
        self.record_literal_facts(rec, literal, notation)
      }
      self.expect_close_paren(open_at)
      { span: { start, end: self.pos, }, node: Literal(literal, notation), }
    }
  }
}

///|
/// How many cycles the turns of a `cat` can last together.
const CAT_CYCLES_LIMIT : Int32 = 10000000

///|
/// A pattern in `cat(…)`, after the number of its cycles if it has one. The whole `cat` can
/// last `left` cycles more.
fn Parser::parse_part_of_cat(
  self : Parser,
  left : Int32,
  depth : Int32,
) -> (MiniExpr, @time.CycleCount) raise SourceProblem {
  self.skip_whitespace()
  let at = self.pos
  let cycles = if !self.at_end() && self.input[at] is ('0'..<='9' | '-' | '.') {
    let count = self.read_number()
    let count = require_integer(
      count, at, "the number before a pattern in cat()",
    )
    self.skip_whitespace()
    guard self.input[self.pos:] is [',', ..] else {
      raise Mistake(
        at,
        "a number in cat() says how many cycles the pattern after it lasts; write a comma and that pattern after \{count}",
      )
    }
    self.pos += 1
    @time.CycleCount(count) catch {
      NonPositiveCycleCount =>
        raise Mistake(
          at,
          "a pattern in cat() lasts one cycle or more, got \{count}",
        )
    }
  } else {
    @time.CycleCount::one()
  }
  guard cycles.count <= left else {
    raise Mistake(
      at,
      "the patterns in cat() last more than \{CAT_CYCLES_LIMIT} cycles together",
    )
  }
  (self.parse_syntax_expr(depth=depth + 1), cycles)
}

///|
/// The method after `receiver` and the `.` at `dot`, applied to `receiver`.
fn Parser::parse_method(
  self : Parser,
  receiver : MiniExpr,
  dot : Int32,
  depth : Int32,
) -> MiniExprNode raise SourceProblem {
  let method_start = self.pos
  let name = self.read_ident()
  match self.read_input(name, method_start, depth) {
    Some(Input(transform)) => return Apply(receiver, transform, dot~)
    Some(InputOrChord(transform, op)) =>
      return ChordOp(
        receiver,
        op,
        method_start,
        input=Some((name, transform)),
        dot~,
      )
    Some(Chord(op)) =>
      return ChordOp(receiver, Ok(op), method_start, input=None, dot~)
    None => ()
  }
  guard (parse_vocab(name) : Method?) is Some(called) else {
    raise unknown_call(
      method_start,
      "unknown method",
      name,
      calls_with_own(self.catalog, Method::all()),
    )
  }
  reading(called, () => {
    self.parse_method_body(called, receiver, dot, method_start, depth)
  })
}

///|
/// What follows the name of a method, applied to `receiver`.
fn Parser::parse_method_body(
  self : Parser,
  called : Method,
  receiver : MiniExpr,
  dot : Int32,
  method_start : Int32,
  depth : Int32,
) -> MiniExprNode raise SourceProblem {
  match called {
    Instrument => {
      let open_at = self.expect_open_paren()
      let (text, at) = self.read_quoted_string_with_start()
      self.expect_close_paren(open_at)
      Instruments(receiver, { text, at, }, dot~)
    }
    Chord(chord_method) =>
      ChordOp(
        receiver,
        Ok(self.parse_chord_op_body(chord_method, method_start)),
        method_start,
        input=None,
        dot~,
      )
    Transform(transform) =>
      Apply(
        receiver,
        self.parse_transform_body(transform, method_start, depth),
        dot~,
      )
  }
}

///|
/// A method whose name is that of an input. Which of the two it is depends on the
/// sound that it is written on.
priv enum InputCall {
  Input(MiniTransform)
  InputOrChord(MiniTransform, Result[MiniChordOp, SourceProblem])
  /// The value cannot be one of the input.
  Chord(MiniChordOp)
}

///|
/// Whether `.name(…)` can mean an input `name` of the instrument, if it has one.
/// `called` is the method of Mini with that name.
/// Only a sound of the text can take the name of a method, and none takes `s`.
fn is_input_method(instrument : @palette.Instrument, called : Method?) -> Bool {
  match called {
    None => true
    Some(Instrument) => false
    Some(_) => instrument.origin is Text
  }
}

///|
/// `(value)` after `.name` where a sound has an input `name`: the same as
/// `.param("name", value)`. `None` if there is no such input. One of the text
/// comes before the method of Mini with its name, but only on that sound. A sound of
/// the text that can follow a pattern comes before both.
fn Parser::read_input(
  self : Parser,
  name : String,
  method_start : Int32,
  depth : Int32,
) -> InputCall? raise SourceProblem {
  if self.read_effect(name, method_start) is Some(call) {
    return Some(Input(Effect(call)))
  }
  let called : Method? = parse_vocab(name)
  guard self.catalog
    .instruments()
    .any(each => is_input_method(each, called) && each.control(name) is Some(_)) else {
    return None
  }
  let read = () => {
    MiniTransform::NamedControl(
      name,
      method_start,
      self.read_method_control_argument(method_start),
    )
  }
  match called {
    Some(Transform(transform)) =>
      match
        self.read_either(read, () => {
          self.parse_transform_body(transform, method_start, depth)
        }) {
        (Some(input), other) =>
          Some(Input(InputOr(name, method_start, input, other)))
        (None, Ok(other)) => Some(Input(other))
        (None, Err(problem)) => raise problem
      }
    Some(Chord(method_)) =>
      match
        self.read_either(read, () => {
          self.parse_chord_op_body(method_, method_start)
        }) {
        (Some(input), op) => Some(InputOrChord(input, op))
        (None, Ok(op)) => Some(Chord(op))
        (None, Err(problem)) => raise problem
      }
    _ => Some(Input(read()))
  }
}

///|
/// Read the same text as the value of an input, and as something else. If neither
/// can read it, the mistake and what the source recognition learns are of the one
/// that reads further. An input whose bracket is only not closed read all that there
/// is. Otherwise it is the second, if they stop at one place.
fn[A, B] Parser::read_either(
  self : Parser,
  input : () -> A raise SourceProblem,
  other : () -> B raise SourceProblem,
) -> (A?, Result[B, SourceProblem]) raise SourceProblem {
  let start = self.pos
  let mark = self.recognition.map(rec => rec.checkpoint())
  let again = () => {
    self.pos = start
    if self.recognition is Some(rec) && mark is Some(mark) {
      rec.retain_before(mark, start)
    }
  }
  let a = Ok(input()) catch { problem => Err(problem) }
  let end = self.pos
  let is_unclosed = a is Err(problem) && problem.at() == Some(start)
  again()
  let b = Ok(other()) catch { problem => Err(problem) }
  match (a, b) {
    (Ok(a), Ok(_)) if self.pos == end => (Some(a), b)
    (Ok(_), _) => {
      again()
      (Some(input()), b)
    }
    (Err(_), Err(_)) if self.pos < end || (self.pos == end && is_unclosed) => {
      again()
      ignore(input())
      (None, b)
    }
    (Err(_), _) => (None, b)
  }
}

///|
/// Parse one or more dot-chained transforms inside `every(n, …)` or `jux(…)`.
fn Parser::parse_transform_chain(
  self : Parser,
  calling_method~ : String,
  depth~ : Int32,
) -> Array[MiniTransform] raise SourceProblem {
  let transforms : Array[MiniTransform] = []
  let mut chain_depth = depth
  while true {
    chain_depth += 1
    guard chain_depth < SYNTAX_NESTING_LIMIT else {
      raise OverLimit(Song(Nesting(limit=SYNTAX_NESTING_LIMIT)))
    }
    let step_start = self.pos
    let name = self.read_ident()
    transforms.push(
      if self.read_input(name, step_start, chain_depth)
        is Some(Input(transform) | InputOrChord(transform, _)) {
        transform
      } else if (parse_vocab(name) : TransformMethod?) is Some(called) {
        reading(called, () => {
          self.parse_transform_body(called, step_start, chain_depth)
        })
      } else if name.is_empty() {
        raise Mistake(
          step_start,
          "\{calling_method}() takes a method here, without a dot before it",
        )
      } else if (parse_vocab(name) : Method?) is Some(_) {
        raise Mistake(
          step_start,
          "'\{name}' cannot be used inside \{calling_method}()",
        )
      } else {
        raise unknown_call(
          step_start,
          "unknown method",
          name,
          calls_with_own(self.catalog, TransformMethod::all()),
        )
      },
    )
    let before_ws = self.pos
    self.skip_whitespace()
    if self.at_end() || self.input[self.pos] != '.' {
      self.pos = before_ws
      break
    }
    self.pos += 1
    self.skip_whitespace()
  }
  transforms
}

///|
fn Parser::parse_transform_body(
  self : Parser,
  called : TransformMethod,
  method_start : Int32,
  depth : Int32,
) -> MiniTransform raise SourceProblem {
  let name = called.name()
  match called {
    Fast => Fast(self.read_positive_factor(method_start, name))
    Slow => Slow(self.read_positive_factor(method_start, name))
    Late => Shift(self.read_rational_offset(method_start, name))
    Early => {
      let offset = self.read_rational_offset(method_start, name)
      let negated = offset.neg_checked() catch {
        _ =>
          raise Mistake(
            method_start,
            "\{name}() offset exceeds exact rational range",
          )
      }
      Shift(negated)
    }
    FadeIn | FadeOut => {
      // `gain(ramp.slow(n))` or `gain(ramp.range(1, 0).slow(n))`: gain
      // multiplies, so the fade scales any other gain, and keeps its end value.
      let cycles = self.read_positive_factor(method_start, name)
      let fade_in = called is FadeIn
      let fade = {
        shape: Ramp,
        low: if fade_in {
          0.0
        } else {
          1.0
        },
        high: if fade_in {
          1.0
        } else {
          0.0
        },
        rate: cycles.inverse(),
        span: None,
      }
      Controls(called, [
        (Gain, { value: Signal(fade), method_at: method_start, }),
      ])
    }
    Gate => {
      let open_at = self.expect_open_paren()
      self.skip_whitespace()
      let value = self.read_number()
      self.skip_whitespace()
      self.expect_close_paren(open_at)
      Controls(called, [
        (GateRatio, { value: Number(value), method_at: method_start, }),
      ])
    }
    Rev => {
      let open_at = self.expect_open_paren()
      self.expect_close_paren(open_at)
      Rev
    }
    Iter => {
      let open_at = self.expect_open_paren()
      self.skip_whitespace()
      let n_dbl = self.read_number()
      self.skip_whitespace()
      self.expect_close_paren(open_at)
      let n = require_integer(n_dbl, method_start, "iter()")
      let cycles = @time.CycleCount(n) catch {
        NonPositiveCycleCount =>
          raise Mistake(
            method_start,
            "iter() requires a positive integer, got \{n}",
          )
      }
      Iter(cycles)
    }
    LoopCycle => {
      let open_at = self.expect_open_paren()
      self.skip_whitespace()
      let start_dbl = self.read_number()
      let start = require_integer(start_dbl, method_start, "loopCycle()")
      self.skip_whitespace()
      let cycles = if self.input[self.pos:] is [',', ..] {
        self.pos += 1
        self.skip_whitespace()
        let cycles_dbl = self.read_number()
        let count = require_integer(cycles_dbl, method_start, "loopCycle()")
        @time.CycleCount(count) catch {
          @time.NonPositiveCycleCount =>
            raise Mistake(
              method_start,
              "loopCycle() requires a positive cycle count, got \{count}",
            )
        }
      } else {
        @time.CycleCount::one()
      }
      self.skip_whitespace()
      self.expect_close_paren(open_at)
      let span = @time.CycleLoop(start, cycles~) catch {
        @time.NegativeCycleStart =>
          raise Mistake(
            method_start,
            "loopCycle() requires a non-negative start cycle, got \{start}",
          )
      }
      LoopCycle(span)
    }
    Scramble => {
      let open_at = self.expect_open_paren()
      self.skip_whitespace()
      let slots_dbl = self.read_number()
      let slots = require_integer(slots_dbl, method_start, "scramble()")
      self.skip_whitespace()
      let probability = if self.input[self.pos:] is [',', ..] {
        self.pos += 1
        self.skip_whitespace()
        let p = self.read_number()
        @pattern.Probability(p) catch {
          @pattern.InvalidProbability(_) =>
            raise Mistake(
              method_start, "scramble() expects a probability between 0 and 1",
            )
        }
      } else {
        @pattern.Probability::one()
      }
      self.skip_whitespace()
      let seed = if self.input[self.pos:] is [',', ..] {
        self.pos += 1
        self.skip_whitespace()
        let seed_dbl = self.read_number()
        require_integer(seed_dbl, method_start, "scramble()")
      } else {
        0
      }
      self.skip_whitespace()
      self.expect_close_paren(open_at)
      let scramble = @pattern.Scramble(slots, probability~, seed~) catch {
        @pattern.NonPositiveSlots(got) =>
          raise Mistake(
            method_start,
            "scramble() requires a positive integer slot count, got \{got}",
          )
        @pattern.NegativeSeed(got) =>
          raise Mistake(
            method_start,
            "scramble() requires a non-negative integer seed, got \{got}",
          )
      }
      Scramble(scramble)
    }
    Ply => {
      let open_at = self.expect_open_paren()
      self.skip_whitespace()
      let n_dbl = self.read_number()
      self.skip_whitespace()
      self.expect_close_paren(open_at)
      let n = require_integer(n_dbl, method_start, "ply()")
      let count = @pattern.PlyCount(n) catch {
        @pattern.NonPositive(v) =>
          raise Mistake(
            method_start,
            "ply() requires a positive integer, got \{v}",
          )
        @pattern.ExceedsLimit(v) =>
          raise Mistake(
            method_start,
            "ply() count must be at most \{@pattern.PLY_COUNT_LIMIT}, got \{v}",
          )
      }
      Ply(count)
    }
    Transpose => {
      let open_at = self.expect_open_paren()
      self.skip_whitespace()
      let n_dbl = self.read_number()
      self.skip_whitespace()
      self.expect_close_paren(open_at)
      let n = require_integer(n_dbl, method_start, "transpose()")
      Transpose(n, at=method_start)
    }
    DegradeBy => {
      let open_at = self.expect_open_paren()
      self.skip_whitespace()
      let p = self.read_number()
      self.skip_whitespace()
      self.expect_close_paren(open_at)
      let p = @pattern.Probability(p) catch {
        _ =>
          raise Mistake(
            method_start, "degradeBy() expects a probability between 0 and 1",
          )
      }
      Degrade(p)
    }
    Lpf | Hpf | Vib => self.read_control_pair(called, method_start)
    Param => {
      let open_at = self.expect_open_paren()
      self.skip_whitespace()
      let (param_name, name_at) = self.read_quoted_string_with_start()
      self.skip_whitespace()
      self.expect_char(',')
      let argument = self.read_control_argument(method_start)
      self.skip_whitespace()
      self.expect_close_paren(open_at)
      NamedControl(param_name, name_at, argument)
    }
    Attack
    | Hold
    | Decay
    | Sustain
    | Release
    | Gain
    | Pan
    | Room
    | Delay
    | Duck
    | Begin
    | End
    | Speed => {
      guard! called.controls() is [key]
      Controls(called, [(key, self.read_method_control_argument(method_start))])
    }
    Slice => {
      let open_at = self.expect_open_paren()
      self.skip_whitespace()
      let n_dbl = self.read_number()
      self.skip_whitespace()
      self.expect_char(',')
      self.skip_whitespace()
      let (text, at) = self.read_quoted_string_with_start()
      self.skip_whitespace()
      self.expect_close_paren(open_at)
      let n = require_integer(n_dbl, method_start, "slice() first argument")
      guard n > 0 else {
        raise Mistake(
          method_start,
          "slice() requires a positive integer count, got \{n}",
        )
      }
      Slice(n, { text, at, })
    }
    Struct => {
      let open_at = self.expect_open_paren()
      self.skip_whitespace()
      let (text, at) = self.read_quoted_string_with_start()
      self.skip_whitespace()
      self.expect_close_paren(open_at)
      Struct({ text, at, })
    }
    LoopAt => LoopAt(self.read_positive_factor(method_start, name))
    Every => {
      let open_at = self.expect_open_paren()
      self.skip_whitespace()
      let n_dbl = self.read_number()
      self.skip_whitespace()
      self.expect_char(',')
      self.skip_whitespace()
      let f = self.parse_transform_chain(calling_method="every", depth~)
      self.skip_whitespace()
      self.expect_close_paren(open_at)
      let n = require_integer(n_dbl, method_start, "every() first argument")
      let n = @time.CycleCount(n) catch {
        @time.NonPositiveCycleCount =>
          raise Mistake(
            method_start,
            "every() requires a positive integer, got \{n}",
          )
      }
      Every(n, f)
    }
    Jux => {
      let open_at = self.expect_open_paren()
      self.skip_whitespace()
      let f = self.parse_transform_chain(calling_method="jux", depth~)
      self.skip_whitespace()
      self.expect_close_paren(open_at)
      Jux(f)
    }
    Off => {
      let open_at = self.expect_open_paren()
      let offset = self.read_rational_value(method_start, name)
      self.skip_whitespace()
      self.expect_char(',')
      self.skip_whitespace()
      let f = self.parse_transform_chain(calling_method="off", depth~)
      self.skip_whitespace()
      self.expect_close_paren(open_at)
      Off(offset, f)
    }
    Superimpose => {
      let open_at = self.expect_open_paren()
      self.skip_whitespace()
      let f = self.parse_transform_chain(calling_method="superimpose", depth~)
      self.skip_whitespace()
      self.expect_close_paren(open_at)
      Superimpose(f)
    }
  }
}

///|
/// The arguments of a 1-or-2-control method (`.lpf`, `.hpf`, `.vib`), after the name.
fn Parser::read_control_pair(
  self : Parser,
  called : TransformMethod,
  method_start : Int32,
) -> MiniTransform raise SourceProblem {
  guard! called.controls() is [cutoff_key, resonance_key]
  let open_at = self.expect_open_paren()
  let settings = [(cutoff_key, self.read_control_argument(method_start))]
  self.skip_whitespace()
  if !self.at_end() && self.input[self.pos] == ',' {
    self.pos += 1
    settings.push((resonance_key, self.read_control_argument(method_start)))
  }
  self.skip_whitespace()
  self.expect_close_paren(open_at)
  Controls(called, settings)
}

///|
/// How deeply calls, brackets and method chains may nest, so that recursive
/// descent cannot exhaust the stack.
const SYNTAX_NESTING_LIMIT : Int32 = 128

///|
fn Parser::parse_chord_op_body(
  self : Parser,
  called : ChordMethod,
  method_start : Int32,
) -> MiniChordOp raise SourceProblem {
  let open_at = self.expect_open_paren()
  self.skip_whitespace()
  fn read_arg() -> (String, StringView, Int32) raise SourceProblem {
    let (text, at) = self.read_quoted_string_with_start()
    self.skip_whitespace()
    self.expect_close_paren(open_at)
    (text, text.trim(chars=" \t\r\n"), at)
  }

  match called {
    VoiceLead => {
      if !self.at_end() && self.input[self.pos] == ')' {
        self.pos += 1
        return Constraint(VoiceLead(Nearest))
      }
      let (text, trimmed, at) = read_arg()
      match trimmed {
        "nearest" => Constraint(VoiceLead(Nearest))
        "common" => Constraint(VoiceLead(CommonTone))
        _ =>
          raise Mistake(
            at,
            "voiceLead() expects \"nearest\" or \"common\" (or no argument), got '\{text}'",
          )
      }
    }
    Range => {
      let (_, trimmed, at) = read_arg()
      Constraint(
        Range(parse_pitch_range_arg(trimmed, at, method_start, "range")),
      )
    }
    Rootless => {
      self.expect_close_paren(open_at)
      Constraint(Rootless)
    }
    Arp => {
      if !self.at_end() && self.input[self.pos] == ')' {
        self.pos += 1
        return Project(Arp(None))
      }
      let (text, at) = self.read_quoted_string_with_start()
      self.skip_whitespace()
      self.expect_close_paren(open_at)
      Project(Arp(Some({ text, at, })))
    }
    Bassline => {
      if !self.at_end() && self.input[self.pos] == ')' {
        self.pos += 1
        return Project(Bassline(None))
      }
      let (_, trimmed, at) = read_arg()
      Project(
        Bassline(
          Some(parse_pitch_range_arg(trimmed, at, method_start, "bassline")),
        ),
      )
    }
    Spacing => {
      let (text, trimmed, at) = read_arg()
      match trimmed {
        "close" => Constraint(Spacing(Close))
        "drop2" => Constraint(Spacing(Drop2))
        _ =>
          raise Mistake(
            at,
            "spacing() expects \"close\" or \"drop2\", got '\{text}'",
          )
      }
    }
    Top => {
      let (text, trimmed, at) = read_arg()
      match
        (@pitch.MidiNote::parse(trimmed), @harmony.PitchClass::parse(trimmed)) {
        (Some(note), _) => Constraint(Top(Pitch(note)))
        (None, Some(pc)) => Constraint(Top(Class(pc)))
        (None, None) =>
          raise Mistake(
            at,
            "top() expects a pitch or pitch class (e.g. \"D4\" or \"D\"), got '\{text}'",
          )
      }
    }
    Bass => {
      let (text, trimmed, at) = read_arg()
      match trimmed {
        "root" => Constraint(Bass(Root))
        _ =>
          match @harmony.PitchClass::parse(trimmed) {
            Some(pc) => Constraint(Bass(Class(pc)))
            None => {
              let parts = trimmed
                .split(" ")
                .filter(part => !part.is_empty())
                .collect()
              if parts is [low_str, high_str] &&
                @pitch.MidiNote::parse(low_str) is Some(_) &&
                @pitch.MidiNote::parse(high_str) is Some(_) {
                raise Mistake(
                  at,
                  "bass() constrains the lowest chord tone (\"root\" or a pitch class like \"G\"); to project a bassline in a register, use .bassline(\"\{trimmed}\")",
                )
              }
              raise Mistake(
                at,
                "bass() expects \"root\" or a pitch class (e.g. \"G\"), got '\{text}'",
              )
            }
          }
      }
    }
  }
}

///|
fn parse_pitch_range_arg(
  trimmed : StringView,
  at : Int32,
  method_start : Int32,
  method_name : String,
) -> @harmony.PitchRange raise SourceProblem {
  let parts = trimmed.split(" ").filter(part => !part.is_empty()).collect()
  guard parts is [low_str, high_str] else {
    raise Mistake(
      at,
      "\{method_name}() expects two pitches separated by a space (e.g. \"C3 D5\")",
    )
  }
  guard @pitch.MidiNote::parse(low_str) is Some(low) else {
    raise Mistake(at, "invalid lower pitch '\{low_str}' in \{method_name}()")
  }
  guard @pitch.MidiNote::parse(high_str) is Some(high) else {
    raise Mistake(at, "invalid upper pitch '\{high_str}' in \{method_name}()")
  }
  @harmony.PitchRange(low, high) catch {
    _ =>
      raise Mistake(
        method_start,
        "\{method_name}() lower pitch must not exceed upper pitch",
      )
  }
}
