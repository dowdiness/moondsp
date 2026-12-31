///|
/// A value of a sound with every call written out.
priv enum Value {
  /// Known before playing.
  Fixed(Double)
  /// The part at this position among the parts of the sound.
  Moving(Int32)
  /// The input at this position among those that the score sets.
  Input(Int32)
  /// What a use of the sound gives, while the sound is checked without one, and what
  /// is made of it. Nothing is wrong with it, as a use can give any value.
  Unknown
}

///|
/// An input that the score sets, with a method of its name or in the brackets of an effect.
priv struct ScoreInput {
  name : String
  usual : Double
  /// The numbers between which the score keeps it, and where they are written, if that is
  /// known.
  given : @palette.EffectValue?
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
  /// The numbers between which it stays, as far as the text says.
  range : @dsp.Range
  /// The part that a sound gives in which this one is `self`.
  mut closed_by : Int32?
  /// Add it to a patch, with a signal for each of `inputs`.
  wire : (Wires, Array[Wire]) -> Wire
  settings : Array[Setting]
  has_pitch : Bool
}

///|
/// The patch in the making, with the control of each input that is heard, and its usual
/// value.
priv struct Wires {
  patch : @moondsp.PatchBuilder[@moondsp.PatchControl]
  inputs : Array[(@moondsp.PatchControl, Double)?]
  mut vibrato : Wire?
}

///|
fn Wires::vibrato(self : Wires) -> Wire {
  match self.vibrato {
    Some(vib) => vib
    None => {
      let vib = self.patch.vibrato(
        rate=self.patch.bind(VibratoRate, default=@moondsp.DEFAULT_VIBRATO_RATE),
        depth=self.patch.bind(VibratoDepth, default=0.0),
      )
      self.vibrato = Some(vib)
      vib
    }
  }
}

///|
fn Wires::set(self : Wires, setting : Setting) -> &@moondsp.SettingInput {
  match setting {
    Number(number) => number as &@moondsp.SettingInput
    Input(index) => {
      let (key, default) = self.inputs[index].unwrap()
      self.patch.bind(key, default~)
    }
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
fn Builder::has_pitch(self : Builder, value : Value) -> Bool {
  match value {
    Moving(part) => self.parts[part].has_pitch
    Fixed(_) | Input(_) | Unknown => false
  }
}

///|
fn Builder::push(
  self : Builder,
  inputs : Array[Value],
  left~ : Float? = None,
  range~ : @dsp.Range = @dsp.Range::anything(),
  settings~ : Array[Setting] = [],
  has_pitch? : Bool,
  wire : (Wires, Array[Wire]) -> Wire,
) -> Value {
  let pitched = match has_pitch {
    Some(v) => v
    None => inputs.iter().any(v => self.has_pitch(v))
  }
  self.parts.push({
    inputs,
    left,
    range,
    closed_by: None,
    wire,
    settings,
    has_pitch: pitched,
  })
  Moving(self.parts.length() - 1)
}

///|
fn Builder::left(self : Builder, value : Value) -> Float? {
  match value {
    Fixed(number) => Some(Float::from_double(number))
    Moving(part) => self.parts[part].left
    Input(_) | Unknown => None
  }
}

///|
/// What a part leaves that is silent once `signal` is, and of which nothing more is known.
fn Builder::left_at_0(self : Builder, signal : Value) -> Float? {
  match self.left(signal) {
    Some(0.0) => Some(0.0)
    _ => None
  }
}

///|
/// A value, and the position in the text that chose it. A name stands for what it was
/// given, and has no position when a note gave it.
priv struct Located {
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
/// The first input that a note does not give, if there is one.
fn Sound::missing_input(self : Sound) -> String? {
  self.inputs
  .iter()
  .find_first(input => input.name != "pitch" && input.usual is None)
  .map(input => input.name)
}

///|
/// The patch a player performs when a note plays this sound, which has no
/// `missing_input`: `pitch` is the pitch of the note, and `.attack`, `.release` and the
/// like of the score change the parts of `envelope`.
///
/// The player applies the gain and pan of a score, and its filters come last
/// here, open until the score sets them.
fn Sound::instrument(
  self : Sound,
  budget : Budget,
) -> @sound_bank.VoicePatch raise {
  let builder = Builder::{
    is_effect: false,
    parts: [],
    inputs: [],
    noises: 0,
    budget,
  }
  let inputs : Array[Located] = []
  for input in self.inputs {
    inputs.push(
      match input {
        { name: "pitch", .. } => { value: builder.note_pitch(), at: FROM_NOTE, }
        { name: "envelope", usual: Some({ kind: Shape(shape), at, }), } =>
          { value: builder.shape(shape, inputs, 0, from_score=true), at, }
        { name, usual: Some({ kind: Number(usual), at, }), } => {
          builder.inputs.push({ name, usual, given: None, min: -FAR, max: FAR, })
          { value: Input(builder.inputs.length() - 1), at, }
        }
        { usual, .. } => builder.expr(usual.unwrap(), inputs, 0)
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
  @sound_bank.VoicePatch::instrument(voices=VOICES, voice=(patch, inputs) => {
    let controls = builder.controls(output, inputs)
    @sound_bank.score_filters(patch, builder.wire(output, patch, controls))
  })
}

///|
/// The patch that a player performs when a score writes this sound after a phrase, with
/// `values` in its brackets. `at` is where its name stands there.
fn Sound::effect(
  self : Sound,
  values : ReadOnlyArray[@palette.EffectValue],
  at : Int32,
) -> @sound_bank.EffectPatch raise Mistake {
  let builder = Builder::{
    is_effect: true,
    parts: [],
    inputs: [],
    noises: 0,
    budget: { steps: 0, },
  }
  let inputs : Array[Located] = []
  // Of each value in the brackets, and of each input of the builder.
  let usual = []
  let controls = []
  for input in self.inputs {
    inputs.push(
      if input.name == SIGNAL {
        // It is over when the notes are.
        let phrase = builder.push([], left=Some(0.0), (wires, _) => {
          wires.patch.input()
        })
        { value: phrase, at, }
      } else if usual.length() < values.length() {
        let given = values[usual.length()]
        let { at, least, .. } = given
        ignore(fixed(least, at~))
        ignore(fixed(given.most, at~))
        let own = if given.may_rest { input.usual_number() } else { least }
        usual.push(own)
        if given.is_fixed() {
          { value: Fixed(least), at, }
        } else {
          let name = input.name
          let given = {
            ..given,
            least: least.min(own),
            most: given.most.max(own),
          }
          builder.inputs.push({
            name,
            usual: own,
            given: Some(given),
            min: -FAR,
            max: FAR,
          })
          controls.push(@sound_bank.effect_input(usual.length() - 1))
          { value: Input(builder.inputs.length() - 1), at, }
        }
      } else {
        // The score was refused if a value is missing.
        builder.expr(input.usual.unwrap(), inputs, 0)
      },
    )
  }
  let output = builder.body(self.body, inputs, 0)
  let sounds_by_itself = !(builder.left(output) is Some(0.0))
  let (_, is_heard) = builder.heard(output)
  let inputs = builder.inputs.mapi((i, input) => {
    if is_heard[i] {
      Some((controls[i], input.usual))
    } else {
      None
    }
  })
  @sound_bank.EffectPatch(
    sounds_by_itself~,
    usual=ReadOnlyArray::from_array(usual),
    patch => builder.wire(output, patch, inputs),
  )
}

///|
/// Tell what is wrong in this sound whatever a use of it gives. Only for a sound that a
/// note cannot play: `instrument` tells all of the others.
fn Sound::check(self : Sound) -> Unit raise Mistake {
  let builder = Builder::{
    // More is allowed in a sound for others than after a phrase.
    is_effect: false,
    parts: [],
    inputs: [],
    noises: 0,
    // What plays does not pay for this.
    budget: { steps: 0, },
  }
  let inputs : Array[Located] = []
  for input in self.inputs {
    // The numbers in a shape are written here. A number alone is a matter of the call.
    if input.usual is Some({ kind: Shape(_), .. } as usual) {
      ignore(builder.expr(usual, inputs, 0))
      // A call that gives another one does not calculate this one.
      builder.budget.steps = 0
    }
    inputs.push({ value: Unknown, at: FROM_NOTE, })
  }
  ignore(builder.body(self.body, inputs, 0))
}

///|
/// What the input is where a pattern in the brackets rests.
fn Input::usual_number(self : Input) -> Double raise Mistake {
  match self.usual {
    Some({ kind: Number(number), .. }) => number
    Some({ at, .. }) => raise Mistake(at, NO_SHAPE)
    None => abort("a score gives this input a value in every step")
  }
}

///|
/// What a score has to know of it to write it after a phrase, if it works on what stands
/// before it.
fn Sound::as_effect(self : Sound) -> @palette.Effect? {
  guard self.inputs.any(input => input.name == SIGNAL) else { return None }
  let inputs = self.inputs.filter(input => {
    !(input.name is (SIGNAL | "envelope" | "pitch"))
  })
  let refusal = if self.inputs.any(input => input.name == "pitch") {
    Some("it has a 'pitch', and the notes before it can have several")
  } else if self.inputs.any(input => input.name == "envelope") {
    Some(NO_SHAPE)
  } else {
    None
  }
  Some(
    @palette.Effect(
      self.name,
      inputs=inputs.map(input => @palette.EffectInput::{
        name: input.name,
        is_needed: input.usual is None,
      }),
      refusal~,
    ),
  )
}

///|
const NO_SHAPE : String = "a shape, such as decay(0.2), cannot start with the notes before it yet"

///|
fn Builder::note_pitch(self : Builder) -> Value {
  self.push([], has_pitch=true, (wires, _) => {
    wires.patch.param(Note, default=440.0, unit=MidiToHz)
  })
}

///|
/// `from_score` lets the score change its parts, so that it ends with its note
/// whatever they are.
fn Builder::shape(
  self : Builder,
  shape : ShapeText,
  locals : Array[Located],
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
  self.push([], left~, range=@dsp.Range::of_envelope(), settings~, (wires, _) => {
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
  controls : @sound_bank.InstrumentBuilder,
) -> Array[(@moondsp.PatchControl, Double)?] raise @palette.ControlSpecError {
  let (_, set) = self.heard(output)
  let inputs = []
  for i, input in self.inputs {
    let { name, usual: default, min, max, .. } = input
    inputs.push(
      // A patch refuses a control that reaches no output.
      if set[i] {
        Some((controls.follow(name, min~, max~, default~).key(), default))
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
  inputs : Array[(@moondsp.PatchControl, Double)?],
) -> Wire {
  let (heard, _) = self.heard(output)
  let wires : Array[Wire] = []
  let wire = value => {
    match value {
      Fixed(number) => patch.constant(number)
      Moving(part) => wires[part]
      Input(index) => {
        let (key, default) = inputs[index].unwrap()
        patch.param(key, default~)
      }
      Unknown => abort("a sound that is only checked is not wired")
    }
  }
  let w : Wires = { patch, inputs, vibrato: None, }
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
        wires.push((part.wire)(w, part.inputs.map(wire)))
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
      Fixed(_) | Unknown => ()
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
  locals : Array[Located],
  depth : Int32,
) -> Value raise Mistake {
  let itself = if body.hears_itself {
    // It comes to an end if the rest does.
    self.push([], left=Some(0.0), (_, _) => {
      abort("the way back of a loop is no part")
    })
  } else {
    // Nothing asks for it, but the names after it are counted from here.
    Fixed(0.0)
  }
  locals.push({ value: itself, at: body.output.at, })
  for value in body.lets {
    locals.push(self.expr(value, locals, depth))
  }
  let output = self.expr(body.output, locals, depth).value
  if itself is Moving(itself) && output is Moving(end) {
    self.parts[itself].closed_by = Some(end)
    if !(self.parts[end].left is Some(0.0)) {
      self.parts[end].left = None
    }
  }
  output
}

///|
/// The longest time ago, in seconds, that a method of the score can set.
const LONGEST_FROM_SCORE : Double = 2.0

///|
/// `signal` as it was `time` ago.
fn Builder::ago(
  self : Builder,
  signal : Value,
  time : Located,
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
    Input(index) => {
      let given = self.inputs[index].given
      let longest = given.map_or(LONGEST_FROM_SCORE, given => given.most)
      self.limit(
        time,
        "ago",
        0.0,
        longest,
        if given is None {
          "from 0 to \{LONGEST_FROM_SCORE} seconds"
        } else {
          "0 seconds or more"
        },
      )
      longest
    }
    Moving(_) => {
      let { most, .. } = self.range(time.value)
      guard most < @double.infinity else {
        raise Mistake(
          time.at,
          "nothing says how long this time can get; limit it, as in min(x, 0.5)",
        )
      }
      most
    }
    // It is not wired.
    Unknown => 0.0
  }
  guard !(signal is Unknown) else { return Unknown }
  // A line has some length.
  let longest_s = longest.max(0.001)
  let range = @dsp.Ago::range(self.range(signal))
  self.push([signal, time.value], left=self.left(signal), range~, (_, inputs) => {
    inputs[0].ago(inputs[1], longest_s~)
  })
}

///|
fn Builder::range(self : Builder, value : Value) -> @dsp.Range {
  match value {
    Fixed(number) => @dsp.Range::only(number)
    Moving(part) => self.parts[part].range
    Input(index) =>
      match self.inputs[index].given {
        Some({ least, most, .. }) => @dsp.Range(least, most)
        None => @dsp.Range::anything()
      }
    Unknown => @dsp.Range::anything()
  }
}

///|
fn Builder::expr(
  self : Builder,
  expr : Expr,
  locals : Array[Located],
  depth : Int32,
) -> Located raise Mistake {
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
  locals : Array[Located],
  depth : Int32,
  at~ : Int32,
) -> Array[Located] raise Mistake {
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
  right : Located,
) -> Value raise Mistake {
  let { value: b, at, } = right
  match (op, a, b) {
    (Divide, _, Fixed(0.0)) => raise Mistake(at, "nothing can be divided by 0")
    (_, _, Unknown) | (Add | Subtract | Multiply, Unknown, _) => Unknown
    (Divide, Unknown, Fixed(_)) => Unknown
    (Add, Fixed(x), Fixed(y)) => fixed(x + y, at~)
    (Add, _, _) => {
      let left = match (self.left(a), self.left(b)) {
        (Some(x), Some(y)) => Some(x + y)
        _ => None
      }
      let range = self.range(a) + self.range(b)
      self.push([a, b], left~, range~, (_, inputs) => inputs[0] + inputs[1])
    }
    (Subtract, _, _) =>
      self.apply(Add, a, {
        value: self.apply(Multiply, b, { value: Fixed(-1.0), at, }),
        at,
      })
    (Multiply, Fixed(x), Fixed(y)) => fixed(x * y, at~)
    (Multiply, _, _) => self.calculate(Multiply, a, b)
    (Divide, Fixed(x), Fixed(y)) => fixed(x / y, at~)
    (Divide, _, Fixed(y)) =>
      self.apply(Multiply, a, { value: fixed(1.0 / y, at~), at, })
    (Divide, _, _) => {
      guard self.range(b).nearest() >= @dsp.LEAST_DIVISOR else {
        raise Mistake(
          at, "this can come to 0, and nothing can be divided by that; keep it away from 0, as in max(x, 0.01)",
        )
      }
      if a is Unknown {
        return Unknown
      }
      self.calculate(Divide, a, b)
    }
  }
}

///|
/// `calculation` of two values, of which at least one moves.
fn Builder::calculate(
  self : Builder,
  calculation : @dsp.Calculation,
  a : Value,
  b : Value,
) -> Value {
  let left = calculation.rest(self.left(a), self.left(b))
  let range = calculation.range(self.range(a), self.range(b))
  match (calculation, a, b) {
    (Multiply, signal, Fixed(level)) | (Multiply, Fixed(level), signal) =>
      self.push([signal], left~, range~, (_, inputs) => inputs[0].gain(level))
    _ =>
      self.push([a, b], left~, range~, (_, inputs) => {
        match calculation {
          Multiply => inputs[0] * inputs[1]
          Divide => inputs[0] / inputs[1]
          Max => inputs[0].max(inputs[1])
          Min => inputs[0].min(inputs[1])
        }
      })
  }
}

///|
/// Refuses `value` for `name`, which takes a number from `least` to `most`, if it is another
/// number. An input is limited to what everything takes that it goes to. What moves is left to
/// the part.
fn Builder::limit(
  self : Builder,
  value : Located,
  name : String,
  least : Double,
  most : Double,
  range : String,
) -> Unit raise Mistake {
  let { value, at, } = value
  let numbers = match value {
    Fixed(number) => [number]
    Input(index) => {
      let input = self.inputs[index]
      input.min = input.min.max(least)
      input.max = input.max.min(most)
      match input {
        { given: Some({ least, most, .. }), .. } => [least, most]
        { usual, .. } => [usual]
      }
    }
    Moving(_) | Unknown => []
  }
  for number in numbers {
    guard number >= least && number <= most else {
      raise Mistake(at, "'\{name}' has to be \{range}, not \{number}")
    }
  }
}

///|
/// `limit` for what takes any number from `least` on.
fn Builder::at_least(
  self : Builder,
  value : Located,
  name : String,
  least : Double,
) -> Unit raise Mistake {
  self.limit(value, name, least, @double.infinity, "\{least} or more")
}

///|
/// `value` as the setting `name`, a number from `least` to `most` that the part
/// keeps. For an unknown value it is any number that the setting takes.
fn Builder::setting(
  self : Builder,
  value : Located,
  name : String,
  least : Double,
  most : Double,
  range : String,
) -> Setting raise Mistake {
  self.limit(value, name, least, most, range)
  match value.value {
    Fixed(number) => Number(number)
    Input(index) => Input(index)
    Unknown => Number(least)
    Moving(_) =>
      raise Mistake(
        value.at,
        "'\{name}' has to be a number that stays the same",
      )
  }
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
