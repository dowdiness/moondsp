///|
/// A value of a sound with every call written out.
priv enum Value {
  /// Known before playing.
  Fixed(Double)
  /// The part at this place among the parts of the sound.
  Moving(Int32)
  /// The input at this place among those that the score sets.
  Input(Int32)
}

///|
/// An input that the score sets with a method of its name.
priv struct ScoreInput {
  name : String
  usual : Double
  /// What everything takes that uses it as it is.
  mut min : Double
  mut max : Double
}

///|
/// As far as a number of a score can go when nothing limits an input.
const FAR : Double = 1000000000.0

///|
/// A number that a part keeps while it plays, or that a score sets.
priv enum Setting {
  Number(Double)
  Input(Int32)
}

///|
/// One part of a sound. It reads only parts before it.
priv struct Part {
  inputs : Array[Value]
  /// What it is once the note is over and every shape that comes to 0 is there.
  /// `None` when it goes on moving. A `Float`, computed in the same steps as the
  /// engine does: with other rounding, 0 here could be a hum there.
  mut left : Float?
  /// The numbers between which it stays, where the text says so.
  range : (Double, Double)?
  /// The most that it can be when each of `inputs` is at most what is given. `None`:
  /// nothing is known unless all of them are 0, and then it is 0.
  reaches : ((Array[Double]) -> Double)?
  /// The part that a sound gives in which this one is `self`.
  mut closed_by : Int32?
  /// Of `self`: by how much the sound can be louder at each turn. Of an `ago`: whether
  /// it is in a loop where that is 1 or more.
  mut growth : Double
  mut can_grow : Bool
  /// Add it to a patch, with a signal for each of `inputs`.
  wire : (Wires, Array[Wire]) -> Wire
  settings : Array[Setting]
}

///|
/// The patch in the making, with the control of each input that is heard.
priv struct Wires {
  patch : @moondsp.PatchBuilder[@moondsp.PatchControl]
  inputs : Array[@player.InstrumentControl?]
}

///|
fn Wires::set(self : Wires, setting : Setting) -> &@moondsp.SettingInput {
  match setting {
    Number(number) => number as &@moondsp.SettingInput
    Input(index) => self.inputs[index].unwrap().bind()
  }
}

///|
type Wire = @moondsp.Signal[@moondsp.PatchControl]

///|
/// For one text, with every call written out. A few lines can call each other
/// in doubles until no machine is fast enough. This is far more than one voice
/// can play in time.
const MAX_STEPS : Int32 = 4096

///|
/// What one text has cost to write out so far.
priv struct Budget {
  mut steps : Int32
  /// The seconds of the past that a note of each sound keeps.
  mut past : Double
}

///|
priv struct Builder {
  /// Whether it stands after a phrase, where nothing says when a note starts.
  is_effect : Bool
  parts : Array[Part]
  /// Those of the sound that a note plays.
  inputs : Array[ScoreInput]
  mut noises : UInt32
  budget : Budget
}

///|
fn Builder::push(
  self : Builder,
  inputs : Array[Value],
  left~ : Float? = None,
  range? : (Double, Double),
  reaches? : (Array[Double]) -> Double,
  settings~ : Array[Setting] = [],
  wire : (Wires, Array[Wire]) -> Wire,
) -> Value {
  self.parts.push({
    inputs,
    left,
    range,
    reaches,
    closed_by: None,
    growth: 0.0,
    can_grow: false,
    wire,
    settings,
  })
  Moving(self.parts.length() - 1)
}

///|
fn Builder::left(self : Builder, value : Value) -> Float? {
  match value {
    Fixed(number) => Some(Float::from_double(number))
    Moving(part) => self.parts[part].left
    Input(_) => None
  }
}

///|
/// A value, and the place that chose it. A name stands for what it was given,
/// and has no place when a note gave it.
priv struct Placed {
  value : Value
  at : Int32
}

///|
const FROM_NOTE : Int32 = -1

///|
/// Enough for a five-note chord in both ears, as the built-in sounds have.
const VOICES : Int32 = 12

///|
const FOREVER : Double = @dsp.FOREVER

///|
/// What a note can do with a sound.
priv enum Played {
  Voices(@player.VoicePatch)
  /// It does not give this input.
  Missing(String)
}

///|
/// The patch a player performs when a note plays this sound: `pitch` is the
/// pitch of the note, and `.attack`, `.release` and the like of the score change the
/// parts of `envelope`.
///
/// The player applies the gain and pan of a score, and its filters come last
/// here, open until the score sets them.
fn Sound::instrument(self : Sound, budget : Budget) -> Played raise {
  let past = budget.past
  let builder = Builder::{
    is_effect: false,
    parts: [],
    inputs: [],
    noises: 0,
    budget,
  }
  let inputs : Array[Placed] = []
  for input in self.inputs {
    inputs.push(
      match input {
        { name: "pitch", .. } => { value: builder.note_pitch(), at: FROM_NOTE, }
        { name: "envelope", usual: Some({ kind: Shape(shape), at, }), } =>
          { value: builder.shape(shape, inputs, 0, from_score=true), at, }
        { name, usual: Some({ kind: Number(usual), at, }), } => {
          builder.inputs.push({ name, usual, min: -FAR, max: FAR, })
          { value: Input(builder.inputs.length() - 1), at, }
        }
        { usual: Some(usual), .. } => builder.expr(usual, inputs, 0)
        { name, .. } => return Missing(name)
      },
    )
  }
  let written = builder.body(self.body, inputs, 0)
  let output = if builder.left(written) is Some(0.0) {
    written
  } else {
    // What nothing brings to an end stops with its note.
    let note = builder.push([], left=Some(0.0), (wires, _) => {
      wires.patch.shape(gate=wires.patch.gate(Gate), ends_with_note=true)
    })
    builder.apply(Multiply, written, { value: note, at: self.at, })
  }
  Voices(
    @player.VoicePatch::instrument(voices=VOICES, voice=(patch, inputs) => {
      let controls = builder.controls(output, inputs)
      @player.score_filters(patch, builder.wire(output, patch, controls))
    }).with_past(budget.past - past),
  )
}

///|
/// The patch that a player performs when a score writes this sound after a phrase, with
/// `values` in its brackets. `at` is where its name stands there.
fn Sound::effect(
  self : Sound,
  values : ReadOnlyArray[(Double, Int32)],
  at : Int32,
) -> @player.EffectPatch raise Mistake {
  let budget = Budget::{ steps: 0, past: 0.0, }
  let builder = Builder::{
    is_effect: true,
    parts: [],
    inputs: [],
    noises: 0,
    budget,
  }
  let inputs : Array[Placed] = []
  let mut given = 0
  for input in self.inputs {
    inputs.push(
      if input.name == SIGNAL {
        // It is over when the notes are.
        let phrase = builder.push([], left=Some(0.0), (wires, _) => {
          wires.patch.input()
        })
        { value: phrase, at, }
      } else if given < values.length() {
        let (value, at) = values[given]
        given += 1
        { value: fixed(value, at~), at, }
      } else if input.usual is Some(usual) {
        builder.expr(usual, inputs, 0)
      } else {
        raise Mistake(at, "it needs a value for '\{input.name}'")
      },
    )
  }
  let output = builder.body(self.body, inputs, 0)
  let hums = !(builder.left(output) is Some(0.0))
  @player.EffectPatch(hums~, past=budget.past, patch => {
    builder.wire(output, patch, [])
  }) catch {
    error => raise Mistake(at, "\{error}")
  }
}

///|
/// What a score has to know of it to write it after a phrase, if it works on what stands
/// before it.
fn Sound::as_effect(self : Sound) -> @sound.Effect? {
  guard self.inputs.any(input => input.name == SIGNAL) else { return None }
  let inputs = self.inputs.filter(input => {
    !(input.name is (SIGNAL | "envelope" | "pitch"))
  })
  let mut needed = 0
  for i, input in inputs {
    if input.usual is None {
      needed = i + 1
    }
  }
  let refusal = if self.inputs.any(input => input.name == "pitch") {
    Some("it has a 'pitch', and the notes before it can have several")
  } else if self.inputs.any(input => input.name == "envelope") {
    Some(NO_SHAPE)
  } else {
    None
  }
  Some(
    @sound.Effect(
      self.name,
      inputs=inputs.map(input => input.name),
      needed~,
      refusal~,
    ),
  )
}

///|
const NO_SHAPE : String = "a shape, such as decay(0.2), cannot start with the notes before it yet"

///|
fn Builder::note_pitch(self : Builder) -> Value {
  self.push([], (wires, _) => {
    wires.patch.param(Note, default=440.0, unit=MidiToHz)
  })
}

///|
/// `from_score` lets the score change its parts, so that it ends with its note
/// whatever they are.
fn Builder::shape(
  self : Builder,
  shape : ShapeText,
  locals : Array[Placed],
  depth : Int32,
  from_score~ : Bool,
) -> Value raise Mistake {
  let part = (name, value : Expr?, most, range) => {
    match value {
      None => None
      Some(value) => {
        let setting = self.setting(
          self.expr(value, locals, depth),
          name,
          0.0,
          most,
          range,
        )
        guard !from_score || setting is Number(_) else {
          raise Mistake(
            value.at,
            "'envelope' is made of numbers, as the score can change them; to use an input, write the shape in the output",
          )
        }
        Some(setting)
      }
    }
  }
  let time = (name, value) => {
    part(
      name,
      value,
      @control.MAX_SECONDS,
      "from 0 to \{@control.MAX_SECONDS} seconds",
    )
  }
  let attack = time("attack", shape.attack).unwrap_or(Setting::Number(0.0))
  let hold = time("hold", shape.hold)
  let sustain = part("sustain", shape.sustain, 1.0, "from 0 to 1")
  let decay = time("decay", shape.decay)
  let release = time("release", shape.release)
  let ends = from_score || (hold is Some(_) && decay is None)
  let comes_to_0 = ends ||
    release is Some(_) ||
    (decay is Some(_) && sustain is (None | Some(Number(0.0))))
  let sustain = sustain.unwrap_or(
    Setting::Number(if decay is Some(_) { 0.0 } else { 1.0 }),
  )
  let settings = [attack, sustain]
  for time in [hold, decay, release] {
    if time is Some(time) {
      settings.push(time)
    }
  }
  let left : Float? = if comes_to_0 { Some(0.0) } else { None }
  self.push([], left~, range=(0.0, 1.0), settings~, (wires, _) => {
    let { patch, .. } = wires
    let set = (control : @moondsp.PatchControl, value : Setting) => {
      match value {
        Number(value) if from_score =>
          patch.bind(control, default=value) as &@moondsp.SettingInput
        _ => wires.set(value)
      }
    }
    patch.shape(
      gate=patch.gate(Gate),
      attack=set(Attack, attack),
      hold=set(Hold, hold.unwrap_or(Number(FOREVER))),
      decay=set(Decay, decay.unwrap_or(Number(FOREVER))),
      sustain=set(Sustain, sustain),
      release=set(Release, release.unwrap_or(Number(FOREVER))),
      ends_with_note=ends,
    )
  })
}

///|
/// The controls of the inputs that are heard.
fn Builder::controls(
  self : Builder,
  output : Value,
  controls : @player.InstrumentBuilder,
) -> Array[@player.InstrumentControl?] raise @sound.ControlSpecError {
  let (_, set) = self.heard(output)
  let inputs = []
  for i, input in self.inputs {
    let { name, usual: default, min, max, } = input
    inputs.push(
      // A patch refuses a control that reaches no output.
      if set[i] {
        Some(controls.follow(name, min~, max~, default~))
      } else {
        None
      },
    )
  }
  inputs
}

///|
fn Builder::wire(
  self : Builder,
  output : Value,
  patch : @moondsp.PatchBuilder[@moondsp.PatchControl],
  inputs : Array[@player.InstrumentControl?],
) -> Wire {
  let (heard, _) = self.heard(output)
  let wires : Array[Wire] = []
  let wire = value => {
    match value {
      Fixed(number) => patch.constant(number)
      Moving(part) => wires[part]
      Input(index) => inputs[index].unwrap().signal()
    }
  }
  /// Up to part `until`, without it.
  fn add(until : Int32) -> Unit {
    while wires.length() < until {
      let i = wires.length()
      let part = self.parts[i]
      if !heard[i] {
        wires.push(patch.constant(0.0))
      } else if part.closed_by is Some(end) {
        ignore(
          patch.feedback(itself => {
            wires.push(itself)
            add(end + 1)
            wires[end]
          }),
        )
      } else {
        wires.push((part.wire)({ patch, inputs, }, part.inputs.map(wire)))
      }
    }
  }

  add(self.parts.length())
  wire(output)
}

///|
/// Which parts reach the output, and which inputs.
fn Builder::heard(self : Builder, output : Value) -> (Array[Bool], Array[Bool]) {
  let heard = Array::make(self.parts.length(), false)
  let set = Array::make(self.inputs.length(), false)
  let hear = value => {
    match value {
      Moving(part) => heard[part] = true
      Input(index) => set[index] = true
      Fixed(_) => ()
    }
  }
  hear(output)
  for i in self.parts.length()>..0 {
    if heard[i] {
      self.parts[i].inputs.each(hear)
      for setting in self.parts[i].settings {
        if setting is Input(index) {
          set[index] = true
        }
      }
    }
  }
  (heard, set)
}

///|
/// `locals` has the inputs, and gets `self` and the `let`s after them.
fn Builder::body(
  self : Builder,
  body : Body,
  locals : Array[Placed],
  depth : Int32,
) -> Value raise Mistake {
  if !body.hears_itself {
    // Nothing asks for it, but it has its place.
    locals.push({ value: Fixed(0.0), at: body.output.at, })
  } else {
    // It comes to an end if the rest does.
    let itself = self.push([], left=Some(0.0), (_, _) => {
      abort("the way back of a loop is no part")
    })
    locals.push({ value: itself, at: body.output.at, })
  }
  for value in body.lets {
    locals.push(self.expr(value, locals, depth))
  }
  let output = self.expr(body.output, locals, depth).value
  if body.hears_itself &&
    locals[locals.length() - body.lets.length() - 1].value is Moving(itself) &&
    output is Moving(end) {
    self.parts[itself].closed_by = Some(end)
    self.judge(itself, end)
    if !(self.parts[end].left is Some(0.0)) {
      self.parts[end].left = None
    }
  }
  output
}

///|
/// Whether the loop from `self` to what the sound gives can get louder and louder.
fn Builder::judge(self : Builder, itself : Int32, end : Int32) -> Unit {
  // How loud each part can be if `self` is 1 and there is nothing else.
  let levels = Array::make(end - itself + 1, 0.0)
  levels[0] = 1.0
  let inner : Map[Int32, Double] = Map([])
  for i in (itself + 1)..<=end {
    let part = self.parts[i]
    if part.closed_by is Some(inner_end) {
      inner[inner_end] = part.growth
    }
    let given = part.inputs.map(value => {
      if value is Moving(from) && from >= itself {
        levels[from - itself]
      } else {
        0.0
      }
    })
    let level = if given.all(level => level == 0.0) {
      0.0
    } else if part.reaches is Some(reaches) {
      reaches(given)
    } else {
      @double.infinity
    }
    levels[i - itself] = match inner.get(i) {
      // All turns of the loop in it together.
      Some(growth) if level > 0.0 =>
        if growth < 1.0 {
          level / (1.0 - growth)
        } else {
          @double.infinity
        }
      _ => level
    }
  }
  let growth = levels[end - itself]
  self.parts[itself].growth = growth
  if !(growth < 1.0) {
    for i, level in levels {
      if level > 0.0 {
        self.parts[itself + i].can_grow = true
      }
    }
  }
}

///|
/// The longest time of a note's past where the text does not say how long it is.
const LONGEST_IN_NOTE : Double = 2.0

///|
/// What a text remembers, in seconds of one note of each sound. With `VOICES` of
/// each that is 64 MB at 48 kHz.
const MAX_PAST : Double = 29.0

///|
/// `signal` as it was `time` ago.
fn Builder::ago(
  self : Builder,
  signal : Value,
  time : Placed,
) -> Value raise Mistake {
  let longest = match time.value {
    Fixed(seconds) => {
      guard seconds >= 0.0 else {
        raise Mistake(
          time.at,
          "a time ago is 0 seconds or more, not \{seconds}",
        )
      }
      seconds
    }
    Input(_) => {
      ignore(
        self.setting(
          time,
          "ago",
          0.0,
          LONGEST_IN_NOTE,
          "from 0 to \{LONGEST_IN_NOTE} seconds",
        ),
      )
      LONGEST_IN_NOTE
    }
    Moving(_) =>
      match self.range(time.value) {
        Some((_, most)) => most
        None if self.is_effect =>
          raise Mistake(
            time.at,
            "nothing says how long this time can get; keep it between two numbers, as in 0.01 + 0.005 * sine(0.5)",
          )
        None => LONGEST_IN_NOTE
      }
  }
  self.budget.past += longest
  // The player counts what effects remember, with that of the notes.
  guard self.is_effect || self.budget.past <= MAX_PAST else {
    raise Mistake(
      time.at,
      "the times ago of all sounds add up to more than \{MAX_PAST} seconds",
    )
  }
  // A line has some length.
  let longest_s = longest.max(0.001)
  let range = match self.range(signal) {
    Some((least, most)) => Some((least.min(0.0), most.max(0.0)))
    None => None
  }
  let at = self.parts.length()
  self.push(
    [signal, time.value],
    left=self.left(signal),
    range?,
    // What a time does that follows the loop, nobody knows.
    reaches=levels => {
      if levels[1] == 0.0 {
        levels[0]
      } else {
        @double.infinity
      }
    },
    (_, inputs) => {
      inputs[0].ago(inputs[1], longest_s~, can_grow=self.parts[at].can_grow)
    },
  )
}

///|
fn Builder::range(self : Builder, value : Value) -> (Double, Double)? {
  match value {
    Fixed(number) => Some((number, number))
    Moving(part) => self.parts[part].range
    Input(_) => None
  }
}

///|
fn Builder::expr(
  self : Builder,
  expr : Expr,
  locals : Array[Placed],
  depth : Int32,
) -> Placed raise Mistake {
  let { kind, at, } = expr
  self.budget.steps += 1
  guard self.budget.steps <= MAX_STEPS else {
    raise Mistake(
      at,
      "the sounds have more than \{MAX_STEPS} calculations with every call written out",
    )
  }
  guard depth < MAX_NESTING else {
    raise Mistake(
      at,
      "this is nested deeper than \{MAX_NESTING} with every call written out",
    )
  }
  let depth = depth + 1
  let value = match kind {
    Number(number) => Fixed(number)
    Local(index) => {
      let { value, at: chosen, } = locals[index]
      return { value, at: if chosen == FROM_NOTE { at } else { chosen }, }
    }
    Shape(shape) => {
      guard !self.is_effect else { raise Mistake(at, NO_SHAPE) }
      self.shape(shape, locals, depth, from_score=false)
    }
    Call({ inputs, body, .. }, args) =>
      self.body(body, self.given(inputs, args, locals, depth, at~), depth)
    Ready({ inputs, part, }, args) =>
      part(self, self.given(inputs, args, locals, depth, at~))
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
/// The value of each input: what the call gives, or what it has by itself. A
/// number that nobody wrote here is a matter of the call.
fn Builder::given(
  self : Builder,
  inputs : Array[Input],
  args : Array[Expr?],
  locals : Array[Placed],
  depth : Int32,
  at~ : Int32,
) -> Array[Placed] raise Mistake {
  let values = []
  for i, arg in args {
    let value = match arg {
      Some(arg) => self.expr(arg, locals, depth)
      None => {
        let usual = inputs[i].usual.unwrap()
        let value = self.expr(usual, values, depth)
        if usual.kind is Number(_) {
          { ..value, at, }
        } else {
          value
        }
      }
    }
    values.push(value)
  }
  values
}

///|
/// Numbers are computed here, once. The rest becomes parts.
fn Builder::apply(
  self : Builder,
  op : Op,
  a : Value,
  right : Placed,
) -> Value raise Mistake {
  let { value: b, at, } = right
  match (op, a, b) {
    (Add, Fixed(x), Fixed(y)) => fixed(x + y, at~)
    (Add, _, _) => {
      let left = match (self.left(a), self.left(b)) {
        (Some(x), Some(y)) => Some(x + y)
        _ => None
      }
      let range = match (self.range(a), self.range(b)) {
        (Some((a, b)), Some((c, d))) => Some((a + c, b + d))
        _ => None
      }
      self.push(
        [a, b],
        left~,
        range?,
        reaches=levels => levels[0] + levels[1],
        (_, inputs) => inputs[0] + inputs[1],
      )
    }
    (Subtract, _, _) =>
      self.apply(Add, a, {
        value: self.apply(Multiply, b, { value: Fixed(-1.0), at, }),
        at,
      })
    (Multiply, Fixed(x), Fixed(y)) => fixed(x * y, at~)
    (Multiply, _, _) => {
      let left = match (self.left(a), self.left(b)) {
        (Some(0.0), _) | (_, Some(0.0)) => Some((0.0 : Float))
        (Some(x), Some(y)) => Some(x * y)
        _ => None
      }
      let range = match (self.range(a), self.range(b)) {
        (Some((a, b)), Some((c, d))) => {
          let ends = [a * c, a * d, b * c, b * d]
          Some(
            (
              ends.fold(init=ends[0], (x, y) => x.min(y)),
              ends.fold(init=ends[0], (x, y) => x.max(y)),
            ),
          )
        }
        _ => None
      }
      match (a, b) {
        (signal, Fixed(level)) | (Fixed(level), signal) =>
          self.push(
            [signal],
            left~,
            range?,
            reaches=levels => levels[0] * level.abs(),
            (_, inputs) => inputs[0].gain(level),
          )
        _ => {
          let most = value => {
            match self.range(value) {
              Some((least, most)) => least.abs().max(most.abs())
              None => @double.infinity
            }
          }
          let (most_a, most_b) = (most(a), most(b))
          self.push(
            [a, b],
            left~,
            range?,
            reaches=levels => {
              if levels[1] == 0.0 {
                levels[0] * most_b
              } else if levels[0] == 0.0 {
                levels[1] * most_a
              } else {
                @double.infinity
              }
            },
            (_, inputs) => inputs[0] * inputs[1],
          )
        }
      }
    }
    (Divide, _, Fixed(0.0)) => raise Mistake(at, "nothing can be divided by 0")
    (Divide, Fixed(x), Fixed(y)) => fixed(x / y, at~)
    (Divide, _, Fixed(y)) =>
      self.apply(Multiply, a, { value: fixed(1.0 / y, at~), at, })
    (Divide, _, _) =>
      raise Mistake(at, "nothing can be divided by a value that moves")
  }
}

///|
/// `value` as the setting `name`, a number from `least` to `most` that the part
/// keeps. An input is limited to what every setting takes that it is.
fn Builder::setting(
  self : Builder,
  value : Placed,
  name : String,
  least : Double,
  most : Double,
  range : String,
) -> Setting raise Mistake {
  let { value, at, } = value
  let number = match value {
    Fixed(number) => number
    Input(index) => self.inputs[index].usual
    Moving(_) =>
      raise Mistake(at, "'\{name}' has to be a number that stays the same")
  }
  guard number >= least && number <= most else {
    raise Mistake(at, "'\{name}' has to be \{range}, not \{number}")
  }
  guard value is Input(index) else { return Number(number) }
  let input = self.inputs[index]
  input.min = input.min.max(least)
  input.max = input.max.min(most)
  Input(index)
}

///|
/// Whether the engine, which plays `Float`, has this number.
fn fits(number : Double) -> Bool {
  Float::from_double(number).is_finite()
}

///|
fn fixed(number : Double, at~ : Int32) -> Value raise Mistake {
  guard fits(number) else { raise Mistake(at, "this number is too large") }
  Fixed(number)
}
