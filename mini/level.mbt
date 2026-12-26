///|
/// `attack(0.01).release(0.2)`: how the level of a note moves. A part that is
/// not written is `None`.
priv struct LevelShape {
  attack : Double?
  hold : Double?
  decay : Double?
  sustain : Double?
  release : Double?
}

///|
/// What `.level(…)` is given: a shape, or what every other control takes.
priv enum LevelArgument {
  Shape(LevelShape)
  Value(ControlArgument)
}

///|
/// The parts of a shape, each a method of Mini with the same meaning or one
/// that only a shape has.
let shape_parts : ReadOnlyArray[@control.Control] = [
  Attack,
  Hold,
  Decay,
  Sustain,
  Release,
]

///|
/// The parts of a shape that `sustain` alone says: it stays at one level until the
/// end of the note, at 1 if there is none.
fn LevelShape::flat(sustain? : Double) -> LevelShape {
  { attack: None, hold: None, decay: None, sustain, release: None, }
}

///|
/// `.level(0.5)`
fn LevelShape::at_level(
  level : Double,
  at : Int32,
) -> LevelShape raise SourceProblem {
  guard @control.Control::Sustain.admits(level) else {
    raise Mistake(at, ".level(...) expects a level between 0 and 1, or a shape")
  }
  LevelShape::flat(sustain=level)
}

///|
/// The value of `part`, also when it is not written, so that nothing is left of
/// the shape that the sound has by itself.
fn LevelShape::value(self : LevelShape, part : @control.Control) -> Double {
  let never = @control.MAX_SECONDS
  match part {
    Attack => self.attack.unwrap_or(0.0)
    Hold => self.hold.unwrap_or(never)
    Decay => self.decay.unwrap_or(never)
    Sustain =>
      self.sustain.unwrap_or(if self.decay is None { 1.0 } else { 0.0 })
    _ => self.release.unwrap_or(never)
  }
}

///|
fn LevelShape::part(self : LevelShape, part : @control.Control) -> Double? {
  match part {
    Attack => self.attack
    Hold => self.hold
    Decay => self.decay
    Sustain => self.sustain
    _ => self.release
  }
}

///|
fn LevelShape::with_part(
  self : LevelShape,
  part : @control.Control,
  value : Double,
) -> LevelShape {
  let value = Some(value)
  match part {
    Attack => { ..self, attack: value, }
    Hold => { ..self, hold: value, }
    Decay => { ..self, decay: value, }
    Sustain => { ..self, sustain: value, }
    _ => { ..self, release: value, }
  }
}

///|
fn shape_part(name : String) -> @control.Control? {
  shape_parts.iter().find_first(part => part.name() == name)
}

///|
/// Whether a shape starts here: the name of a part and its bracket.
fn Parser::at_shape(self : Parser) -> Bool {
  let start = self.pos
  let name = self.read_ident()
  let found = shape_part(name) is Some(_) &&
    !self.at_end() &&
    self.input[self.pos] == '('
  self.pos = start
  found
}

///|
/// Parts after one another, each once.
fn Parser::read_shape(self : Parser) -> LevelShape raise SourceProblem {
  let mut shape = LevelShape::flat()
  while true {
    let at = self.pos
    let name = self.read_ident()
    guard shape_part(name) is Some(part) else {
      raise Mistake(
        at,
        "a shape is made of attack, hold, decay, sustain and release, got '\{name}'",
      )
    }
    guard shape.part(part) is None else {
      raise Mistake(at, "'\{name}' is given twice")
    }
    let open_at = self.expect_open_paren()
    self.skip_whitespace()
    let value = self.read_number()
    self.skip_whitespace()
    self.expect_close_paren(open_at)
    guard part.admits(value) &&
      (part is Sustain || value <= @control.MAX_SHAPE_SECONDS) else {
      raise Mistake(
        at,
        if part is Sustain {
          control_domain_message(part)
        } else {
          "\{name}() in a shape expects seconds between 0 and \{@control.MAX_SHAPE_SECONDS}"
        },
      )
    }
    shape = shape.with_part(part, value)
    let end = self.pos
    self.skip_whitespace()
    guard !self.at_end() && self.input[self.pos] == '.' else {
      self.pos = end
      break
    }
    self.pos += 1
    self.skip_whitespace()
  }
  shape
}

///|
/// `(…)` after `.level`: a shape, its name, or a value.
fn Parser::read_level_argument(
  self : Parser,
  method_at : Int32,
) -> LevelArgument raise SourceProblem {
  let open_at = self.expect_open_paren()
  self.skip_whitespace()
  let start = self.pos
  let argument : LevelArgument = if self.at_shape() {
    Shape(self.read_shape())
  } else if self.shapes.get(self.read_ident()) is Some(shape) {
    Shape(shape)
  } else {
    self.pos = start
    Value(self.read_control_argument(method_at))
  }
  self.skip_whitespace()
  self.expect_close_paren(open_at)
  argument
}

///|
/// The words of `.level("…")`: names of shapes, and numbers for a level that
/// stays.
fn level_steps(
  shapes : Map[String, LevelShape],
) -> NotationVocabulary[LevelShape] {
  {
    read_word: cursor => {
      let start = cursor.pos
      let name = cursor.read_ident()
      if name.is_empty() {
        let { value: level, } = cursor.read_control_number()
        return LevelShape::at_level(level, cursor.offset + start)
      }
      guard shapes.get(name) is Some(shape) else {
        let message = if shape_part(name) is Some(_) {
          "a shape in a pattern needs a name: let short = \{name}(0.1);"
        } else if @score.SignalShape::parse(name) is Some(_) {
          "a step cannot be a signal; write .level(\{name}) without quotes"
        } else {
          "there is no shape '\{name}'; name one with let \{name} = attack(0.1);"
        }
        raise cursor.mistake(start, message)
      }
      shape
    },
    random_drop: Refused("level"),
  }
}

///|
/// Steps without a gap that all have one value are that value.
fn NotationSyntax::one_or_steps(
  self : NotationSyntax[LevelShape],
  value : (LevelShape) -> Double,
) -> ControlValue {
  let values : Array[Double] = []
  let coverage = self.coverage((step, _) => {
    let number = value(step)
    if !values.contains(number) {
      values.push(number)
    }
  })
  match (coverage, values) {
    (Continuous, [number]) => Number(number)
    _ => Steps(self.map(step => ControlNumber::{ value: value(step), }))
  }
}

///|
/// `.level(…)` on the pattern `child`. On the sounds that a score can shape, a shape
/// or a number gives a value for every part, which a note keeps. A signal moves the
/// level of a note that sounds, whatever its shape is, so it is the amount. As
/// neither touches what the other sets, no order or gap mixes them up.
fn Parser::resolve_level(
  self : Parser,
  span : MiniSpan,
  child : ExprId,
  method_at : Int32,
  argument : LevelArgument,
) -> ExprId raise SourceProblem {
  let amount = self.named_control(child, "level", method_at)
  let sounds = self.expressions[child.0].sounds
  let takes_shape = sound => self.catalog.shaping(sound) is Whole
  if !sounds.any(takes_shape) {
    guard argument is Value(value) else {
      raise Mistake(
        method_at,
        "the input 'level' of '\{amount.owners[0].0.name()}' is a number and takes no shape",
      )
    }
    return self.append_expression(
      span,
      Apply(child, Control(Declared(amount), value.read_declared(amount))),
    )
  }
  if sounds.iter().find_first(sound => !takes_shape(sound)) is Some(sound) {
    raise Mistake(
      method_at,
      "'\{sound.name()}' has no level that a score can shape; give .level(...) only to sounds that have one",
    )
  }
  let parts : (@control.Control) -> ControlValue = match argument {
    Shape(shape) => part => Number(shape.value(part))
    Value({ value: Number(level), .. }) => {
      let shape = LevelShape::at_level(level, method_at)
      part => Number(shape.value(part))
    }
    Value({ value: Steps(quoted), .. }) => {
      let steps = quoted.parse(level_steps(self.shapes))
      part => steps.one_or_steps(shape => shape.value(part))
    }
    Value({ value: Signal(signal), .. }) => {
      for end in [signal.low, signal.high] {
        ignore(LevelShape::at_level(end, method_at))
      }
      return self.append_expression(
        span,
        Apply(child, Control(Declared(amount), Signal(signal))),
        sets_level=true,
      )
    }
  }
  shape_parts.fold(init=child, (shaped, part) => {
    self.append_expression(
      span,
      Apply(shaped, Control(Common(part), parts(part))),
      sets_level=true,
    )
  })
}

///|
/// `.attack`, `.hold` and `.release` are for sounds that have a level to change.
/// Gives the most that `key` can be if that is less than usual: in a shape, no time
/// is longer than an hour.
fn Parser::check_level_part(
  self : Parser,
  child : ExprId,
  key : @control.Control,
  method_at : Int32,
) -> Double? raise SourceProblem {
  let sounds = self.expressions[child.0].sounds
  guard key is (Attack | Hold | Release) else { return None }
  if sounds.any(sound => self.catalog.shaping(sound) is Whole) {
    return Some(@control.MAX_SHAPE_SECONDS)
  }
  guard !sounds.is_empty() &&
    sounds.all(sound => self.catalog.shaping(sound) is Fixed) else {
    return None
  }
  let names = or_list(sounds.iter().map(sound => "'\{sound.name()}'").collect())
  raise Mistake(
    method_at,
    ".\{key}(...) changes nothing here: there is no level to shape in \{names}",
  )
}
