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
/// A process, and the processes above it, which are the ones it can use. So
/// none can call itself, and a later one of the same name changes nothing.
priv struct Known {
  params : Array[Param]
  body : Body
  above : Processes
}

///|
type Processes = Map[String, Known]

///|
/// A few lines can call each other in doubles until no machine is fast enough.
/// This is far more than one voice can play in time.
const MAX_STEPS : Int32 = 4096

///|
priv struct Builder {
  parts : Array[Part]
  /// For each part, whether it is 0, or fades to it, once every envelope of
  /// the note has ended.
  ends : Array[Bool]
  mut pitch : Value?
  mut noises : UInt32
  mut steps : Int32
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
/// The names that one body can read.
priv struct Scope {
  /// Only an instrument knows its note. What a process depends on is in its
  /// params.
  has_note : Bool
  values : Map[String, Value]
  processes : Processes
}

///|
fn Body::sound(
  self : Body,
  processes : Processes,
) -> Sound raise @mini.SourceProblem {
  let builder = Builder::{
    parts: [],
    ends: [],
    pitch: None,
    noises: 0,
    steps: 0,
  }
  let output = builder.body(self, {
    has_note: true,
    values: Map([]),
    processes,
  })
  guard builder.ends(output) else {
    raise Mistake(
      self.output.at,
      "this sound never stops; multiply it by 'decay(...)' or 'adsr(...)'",
    )
  }
  { parts: builder.parts, output, }
}

///|
fn Builder::body(
  self : Builder,
  body : Body,
  scope : Scope,
) -> Value raise @mini.SourceProblem {
  for (name, at, value) in body.lets {
    guard !scope.values.contains(name) else {
      raise Mistake(at, "'\{name}' is already defined")
    }
    scope.values[name] = self.expr(value, scope)
  }
  self.expr(body.output, scope)
}

///|
fn Builder::expr(
  self : Builder,
  expr : Expr,
  scope : Scope,
) -> Value raise @mini.SourceProblem {
  self.steps += 1
  guard self.steps <= MAX_STEPS else {
    raise Mistake(
      expr.at,
      "this instrument has more than \{MAX_STEPS} calculations with every process written out",
    )
  }
  match expr.kind {
    Number(number) => Fixed(number)
    Name(name) => {
      guard scope.values.get(name) is Some(value) else {
        raise Mistake(expr.at, "'\{name}' is not defined above this line")
      }
      value
    }
    Note(value) => {
      guard scope.has_note else {
        raise Mistake(expr.at, "a process cannot read a note; give it a param")
      }
      match value {
        Held => self.push(Held, ends=true)
        Pitch =>
          if self.pitch is Some(pitch) {
            pitch
          } else {
            let pitch = self.push(Pitch, ends=false)
            self.pitch = Some(pitch)
            pitch
          }
      }
    }
    Apply(op, left, right) => {
      let a = self.expr(left, scope)
      let b = self.expr(right, scope)
      self.apply(op, a, b, at=right.at)
    }
    Call(name, args) =>
      if scope.processes.get(name) is Some({ params, body, above, }) {
        let values = self.arguments(name, params, args, scope, at=expr.at)
        self.body(body, {
          has_note: false,
          values: Map::from_array(
            [
              for i, param in params => (param.name, values[i].0)
            ],
          ),
          processes: above,
        })
      } else if ready_params(name) is Some(params) {
        self.ready(name, self.arguments(name, params, args, scope, at=expr.at))
      } else {
        raise Mistake(expr.at, "there is no '\{name}' above this line")
      }
  }
}

///|
/// The value of each param, and where it is written.
fn Builder::arguments(
  self : Builder,
  name : String,
  params : Array[Param],
  args : Array[Arg],
  scope : Scope,
  at~ : Int32,
) -> Array[(Value, Int32)] raise @mini.SourceProblem {
  let given : Array[(Value, Int32)?] = Array::make(params.length(), None)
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
    given[place] = Some((self.expr(arg.value, scope), arg.value.at))
  }
  [
    for i, param in params => {
      match (given[i], param.usual) {
        (Some(value), _) => value
        (None, Some(usual)) => (Fixed(usual), at)
        (None, None) => raise Mistake(at, "'\{name}' needs '\{param.name}'")
      }
    }
  ]
}

///|
/// Numbers are computed here, once. The rest becomes parts.
fn Builder::apply(
  self : Builder,
  op : Op,
  a : Value,
  b : Value,
  at~ : Int32,
) -> Value raise @mini.SourceProblem {
  match (op, a, b) {
    (Add, Fixed(x), Fixed(y)) => finite(x + y, at~)
    (Subtract, Fixed(x), Fixed(y)) => finite(x - y, at~)
    (Multiply, Fixed(x), Fixed(y)) => finite(x * y, at~)
    (Divide, Fixed(x), Fixed(y)) => finite(x / y, at~)
    (Add, _, _) => self.push(Sum(a, b), ends=self.ends(a) && self.ends(b))
    (Subtract, _, _) =>
      self.apply(Add, a, self.apply(Multiply, b, Fixed(-1.0), at~), at~)
    (Multiply, _, _) =>
      self.push(Product(a, b), ends=self.ends(a) || self.ends(b))
    (Divide, _, Fixed(y)) => self.apply(Multiply, a, finite(1.0 / y, at~), at~)
    (Divide, _, Moving(_)) =>
      raise Mistake(
        at, "a sound can only be divided by a number that stays the same",
      )
  }
}

///|
fn finite(value : Double, at~ : Int32) -> Value raise @mini.SourceProblem {
  guard !value.is_nan() && !value.is_inf() else {
    raise Mistake(at, "this gives no number, as a division by 0 does")
  }
  Fixed(value)
}
