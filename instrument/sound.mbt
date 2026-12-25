///|
/// A value of an instrument with every call written out.
priv enum Value {
  /// Known before playing.
  Fixed(Double)
  /// The part at this place among the parts of the sound.
  Moving(Int32)
}

///|
/// One part of a sound. It reads only parts before it.
priv struct Part {
  inputs : Array[Value]
  /// Whether it is 0, or fades to it, once every envelope of the note has ended.
  ends : Bool
  /// Add it to a patch, with a signal for each of `inputs`.
  wire : (Wires, Array[Wire]) -> Wire
}

///|
type Wires = @moondsp.PatchBuilder[@moondsp.Control]

///|
type Wire = @moondsp.Signal[@moondsp.Control]

///|
/// For one text, with every process written out. A few lines can call each other
/// in doubles until no machine is fast enough. This is far more than one voice
/// can play in time.
const MAX_STEPS : Int32 = 4096

///|
/// What one text has cost to write out so far.
priv struct Budget {
  mut steps : Int32
}

///|
priv struct Builder {
  parts : Array[Part]
  mut noises : UInt32
  budget : Budget
}

///|
fn Builder::push(
  self : Builder,
  inputs : Array[Value],
  ends~ : Bool,
  wire : (Wires, Array[Wire]) -> Wire,
) -> Value {
  self.parts.push({ inputs, ends, wire, })
  Moving(self.parts.length() - 1)
}

///|
fn Builder::ends(self : Builder, value : Value) -> Bool {
  match value {
    Fixed(number) => number == 0.0
    Moving(part) => self.parts[part].ends
  }
}

///|
/// A value, and the place that chose it. A name stands for what it was given.
priv struct Placed {
  value : Value
  at : Int32
}

///|
/// Enough for a five-note chord in both ears, as the built-in sounds have.
const VOICES : Int32 = 12

///|
/// The patch a player performs. The player applies the gain and pan of a score,
/// and its filters come last here, open until the score sets them.
fn Body::instrument(self : Body, budget : Budget) -> @player.VoicePatch raise {
  let builder = Builder::{ parts: [], noises: 0, budget, }
  let output = builder.body(self, [], 0)
  guard builder.ends(output) else {
    raise @mini.SourceProblem::Mistake(
      self.output.at,
      "this sound never stops; multiply it by 'decay(...)', 'adsr(...)' or 'note.held'",
    )
  }
  @player.VoicePatch::build(voices=VOICES, patch => {
    @player.score_filters(patch, builder.wire(output, patch))
  })
}

///|
fn Builder::wire(self : Builder, output : Value, patch : Wires) -> Wire {
  let heard = self.heard(output)
  let wires : Array[Wire] = []
  let wire = value => {
    match value {
      Fixed(number) => patch.constant(number)
      Moving(part) => wires[part]
    }
  }
  for i, part in self.parts {
    wires.push(
      // A patch refuses a control that reaches no output.
      if heard[i] {
        (part.wire)(patch, part.inputs.map(wire))
      } else {
        patch.constant(0.0)
      },
    )
  }
  wire(output)
}

///|
/// Which parts reach the output.
fn Builder::heard(self : Builder, output : Value) -> Array[Bool] {
  let heard = Array::make(self.parts.length(), false)
  let hear = value => if value is Moving(part) { heard[part] = true }
  hear(output)
  for i in self.parts.length()>..0 {
    if heard[i] {
      self.parts[i].inputs.each(hear)
    }
  }
  heard
}

///|
/// `locals` has the params, and gets the `let`s after them.
fn Builder::body(
  self : Builder,
  body : Body,
  locals : Array[Placed],
  depth : Int32,
) -> Value raise @mini.SourceProblem {
  for value in body.lets {
    locals.push(self.expr(value, locals, depth))
  }
  self.expr(body.output, locals, depth).value
}

///|
fn Builder::expr(
  self : Builder,
  expr : Expr,
  locals : Array[Placed],
  depth : Int32,
) -> Placed raise @mini.SourceProblem {
  let { kind, at, } = expr
  self.budget.steps += 1
  guard self.budget.steps <= MAX_STEPS else {
    raise Mistake(
      at,
      "the instruments have more than \{MAX_STEPS} calculations with every process written out",
    )
  }
  guard depth < MAX_NESTING else {
    raise Mistake(
      at,
      "this is nested deeper than \{MAX_NESTING} with every process written out",
    )
  }
  let depth = depth + 1
  let value = match kind {
    Number(number) => Fixed(number)
    Local(index) => return locals[index]
    Note(Held) =>
      self.push([], ends=true, (patch, _) => patch.adsr(gate=patch.gate(Gate)))
    Note(Pitch) =>
      self.push([], ends=false, (patch, _) => {
        patch.param(Note, default=440.0, unit=MidiToHz)
      })
    Process({ body, .. }, args) =>
      self.body(body, self.all(args, locals, depth), depth)
    Ready({ params, part, }, args) =>
      part(self, { params, values: self.all(args, locals, depth), })
    Chain(first, rest) => {
      let mut left = self.expr(first, locals, depth).value
      for item in rest {
        let (op, right) = item
        left = self.apply(op, left, self.expr(right, locals, depth))
      }
      left
    }
  }
  { value, at, }
}

///|
fn Builder::all(
  self : Builder,
  args : Array[Expr],
  locals : Array[Placed],
  depth : Int32,
) -> Array[Placed] raise @mini.SourceProblem {
  [
    for arg in args => self.expr(arg, locals, depth)
  ]
}

///|
/// Numbers are computed here, once. The rest becomes parts.
fn Builder::apply(
  self : Builder,
  op : Op,
  a : Value,
  right : Placed,
) -> Value raise @mini.SourceProblem {
  let { value: b, at, } = right
  match (op, a, b) {
    (Add, Fixed(x), Fixed(y)) => fixed(x + y, at~)
    (Add, _, _) =>
      self.push([a, b], ends=self.ends(a) && self.ends(b), (_, inputs) => {
        inputs[0] + inputs[1]
      })
    (Subtract, _, _) =>
      self.apply(Add, a, {
        value: self.apply(Multiply, b, { value: Fixed(-1.0), at, }),
        at,
      })
    (Multiply, Fixed(x), Fixed(y)) => fixed(x * y, at~)
    (Multiply, Moving(_) as signal, Fixed(level))
    | (Multiply, Fixed(level), Moving(_) as signal) =>
      self.push([signal], ends=self.ends(signal) || level == 0.0, (_, inputs) => {
        inputs[0].gain(level)
      })
    (Multiply, Moving(_), Moving(_)) =>
      self.push([a, b], ends=self.ends(a) || self.ends(b), (_, inputs) => {
        inputs[0] * inputs[1]
      })
    (Divide, _, Fixed(0.0)) => raise Mistake(at, "nothing can be divided by 0")
    (Divide, Fixed(x), Fixed(y)) => fixed(x / y, at~)
    (Divide, _, Fixed(y)) =>
      self.apply(Multiply, a, { value: fixed(1.0 / y, at~), at, })
    (Divide, _, Moving(_)) =>
      raise Mistake(
        at, "a sound can only be divided by a number that stays the same",
      )
  }
}

///|
/// Whether the engine, which plays `Float`, has this number.
fn fits(number : Double) -> Bool {
  Float::from_double(number).is_finite()
}

///|
fn fixed(number : Double, at~ : Int32) -> Value raise @mini.SourceProblem {
  guard fits(number) else { raise Mistake(at, "this number is too large") }
  Fixed(number)
}
