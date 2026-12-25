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
priv enum Part {
  Pitch
  Held
  Oscillator(@moondsp.Waveform, pitch~ : Value, bend~ : Value)
  Noise(UInt32)
  Decay(Double)
  Adsr(attack~ : Double, decay~ : Double, sustain~ : Double, release~ : Double)
  Filter(@moondsp.FilterMode, Value, cutoff~ : Value, q~ : Double)
  Sum(Value, Value)
  Product(Value, Value)
}

///|
/// A checked instrument: nothing in it can fail to become a patch because of
/// how the parts are connected.
priv struct Sound {
  parts : Array[Part]
  output : Value
}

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
  /// For each part, whether it is 0, or fades to it, once every envelope of
  /// the note has ended.
  ends : Array[Bool]
  mut pitch : Value?
  mut noises : UInt32
  mut nesting : Int32
  budget : Budget
}

///|
fn Builder::push(self : Builder, part : Part, ends~ : Bool) -> Value {
  self.parts.push(part)
  self.ends.push(ends)
  Moving(self.parts.length() - 1)
}

///|
fn Builder::ends(self : Builder, value : Value) -> Bool {
  match value {
    Fixed(number) => number == 0.0
    Moving(part) => self.ends[part]
  }
}

///|
/// A value, and the place that chose it. A name stands for what it was given.
priv struct Placed {
  value : Value
  at : Int32
}

///|
fn Body::sound(self : Body, budget : Budget) -> Sound raise @mini.SourceProblem {
  let builder = Builder::{
    parts: [],
    ends: [],
    pitch: None,
    noises: 0,
    nesting: 0,
    budget,
  }
  let output = builder.body(self, [])
  guard builder.ends(output) else {
    raise Mistake(
      self.output.at,
      "this sound never stops; multiply it by 'decay(...)', 'adsr(...)' or 'note.held'",
    )
  }
  { parts: builder.parts, output, }
}

///|
fn Builder::body(
  self : Builder,
  body : Body,
  params : Array[Placed],
) -> Value raise @mini.SourceProblem {
  let locals = params.copy()
  for value in body.lets {
    locals.push(self.expr(value, locals))
  }
  self.expr(body.output, locals).value
}

///|
fn Builder::expr(
  self : Builder,
  expr : Expr,
  locals : Array[Placed],
) -> Placed raise @mini.SourceProblem {
  let { kind, at, } = expr
  self.budget.steps += 1
  guard self.budget.steps <= MAX_STEPS else {
    raise Mistake(
      at,
      "the instruments have more than \{MAX_STEPS} calculations with every process written out",
    )
  }
  if kind is Local(index) {
    return locals[index]
  }
  guard self.nesting < MAX_NESTING else {
    raise Mistake(
      at,
      "this is nested deeper than \{MAX_NESTING} with every process written out",
    )
  }
  self.nesting += 1
  let value = match kind {
    Number(number) => Fixed(number)
    Local(index) => locals[index].value
    Note(Held) => self.push(Held, ends=true)
    Note(Pitch) =>
      if self.pitch is Some(pitch) {
        pitch
      } else {
        let pitch = self.push(Pitch, ends=false)
        self.pitch = Some(pitch)
        pitch
      }
    Process({ body, .. }, args) => self.body(body, self.all(args, locals))
    Ready(name, args) => self.ready(name, self.all(args, locals))
    Chain(first, rest) => {
      let mut left = self.expr(first, locals).value
      for item in rest {
        let (op, right) = item
        left = self.apply(op, left, self.expr(right, locals))
      }
      left
    }
  }
  self.nesting -= 1
  { value, at, }
}

///|
fn Builder::all(
  self : Builder,
  args : Array[Expr],
  locals : Array[Placed],
) -> Array[Placed] raise @mini.SourceProblem {
  [
    for arg in args => self.expr(arg, locals)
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
    (Add, _, _) => self.push(Sum(a, b), ends=self.ends(a) && self.ends(b))
    (Subtract, _, _) =>
      self.apply(Add, a, {
        value: self.apply(Multiply, b, { value: Fixed(-1.0), at, }),
        at,
      })
    (Multiply, Fixed(x), Fixed(y)) => fixed(x * y, at~)
    (Multiply, _, _) =>
      self.push(Product(a, b), ends=self.ends(a) || self.ends(b))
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
