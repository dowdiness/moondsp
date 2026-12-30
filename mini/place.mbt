// A sound of the text that a score writes after a phrase, as `.echo(0.3)`
// (docs/plans/2026-12-28-sounds-after-a-phrase.md).

///|
/// One written effect with the values in its brackets, as written or as read.
priv struct PlaceCall[V] {
  name : String
  /// Its number among the effects of the catalog.
  effect : Int32
  values : Array[V]
  /// All of the call but the dot.
  span : MiniSpan
}

///|
/// A value in the brackets of an effect, and where it is.
priv struct WrittenValue {
  value : MiniValue[QuotedNotation]
  at : Int32
}

///|
priv struct GivenValue {
  value : ControlValue
  as_known : @palette.EffectValue
}

///|
/// The methods that no effect can take the place of. They move or change all that is
/// written before them, or say what sounds.
fn Method::is_of_the_line(self : Method) -> Bool {
  match self {
    Instrument => true
    Chord(_) => false
    Transform(transform) =>
      transform
      is (Fast
      | Slow
      | Late
      | Early
      | Rev
      | Iter
      | LoopCycle
      | Scramble
      | Ply
      | LoopAt
      | Every
      | Jux
      | Off
      | Superimpose
      | Param)
  }
}

///|
/// `(0.3, 2)` after the name of an effect. `None` if `name` is none.
fn Parser::read_effect(
  self : Parser,
  name : String,
  method_start : Int32,
) -> PlaceCall[WrittenValue]? raise SourceProblem {
  guard self.catalog.effect(name) is Some((number, effect)) else { return None }
  if (parse_vocab(name) : Method?) is Some(called) && called.is_of_the_line() {
    raise Mistake(
      method_start,
      "'\{name}' is a method of Mini, and also a sound of this text; give the sound another name",
    )
  }
  if effect.refusal is Some(refusal) {
    raise Mistake(method_start, "'\{name}' cannot follow a pattern: \{refusal}")
  }
  let open_at = self.expect_open_paren()
  let values : Array[WrittenValue] = []
  self.skip_whitespace()
  if !self.at_end() && self.input[self.pos] != ')' {
    while true {
      self.skip_whitespace()
      let at = self.pos
      let value = self.read_control_value()
      guard values.length() < effect.inputs.length() else {
        raise Mistake(
          at,
          match effect.inputs.iter().collect() {
            [] => "'\{name}' takes no value"
            [only] => "'\{name}' takes one value: \{only.name}"
            all => {
              let names = all.iter().map(input => input.name).join(", ")
              "'\{name}' takes \{all.length()} values: \{names}"
            }
          },
        )
      }
      values.push({ value, at, })
      self.skip_whitespace()
      if self.at_end() || self.input[self.pos] != ',' {
        break
      }
      self.pos += 1
    }
  }
  self.expect_close_paren(open_at)
  for i in values.length()..<effect.inputs.length() {
    guard !effect.inputs[i].is_needed else {
      raise Mistake(
        method_start,
        "'\{name}' needs a value for '\{effect.inputs[i].name}'",
      )
    }
  }
  let span : MiniSpan = { start: method_start, end: self.pos, }
  // As a signal has: it goes on sounding when the text around it is changed.
  if self.recognition is Some(rec) {
    rec.atoms.push({ kind: "effect", span, })
  }
  Some({ name, effect: number, values, span, })
}

///|
/// The values of an effect, with the notation in them read.
fn Parser::read_values(
  self : Parser,
  call : PlaceCall[WrittenValue],
) -> PlaceCall[GivenValue] raise SourceProblem {
  let { inputs, .. } = self.catalog.effects()[call.effect]
  let values = []
  for i, written in call.values {
    let { name, is_needed, } = inputs[i]
    let given = written.read(name)
    guard !given.as_known.may_rest || !is_needed else {
      raise Mistake(
        written.at,
        "'\{name}' of '\{call.name}' has no value while this pattern rests; give it one in every step, or give '\{name}' a value of its own",
      )
    }
    values.push(given)
  }
  { name: call.name, effect: call.effect, values, span: call.span, }
}

///|
fn WrittenValue::read(
  self : WrittenValue,
  name : String,
) -> GivenValue raise SourceProblem {
  let { at, value, } = self
  match value {
    Number(number) =>
      {
        value: Number(number),
        as_known: { at, least: number, most: number, may_rest: false, },
      }
    Signal(signal) => {
      let { low, high, .. } = signal
      {
        value: Signal(signal),
        as_known: {
          at,
          least: low.min(high),
          most: low.max(high),
          may_rest: false,
        },
      }
    }
    Steps(quoted) => {
      let notation = quoted.control_numbers(name, _ => true)
      let mut range : (Double, Double)? = None
      let coverage = notation.coverage((number, _) => {
        let { value: number, } = number
        range = match range {
          None => Some((number, number))
          Some((least, most)) => Some((least.min(number), most.max(number)))
        }
      })
      guard range is Some((least, most)) else {
        raise Mistake(at, "this pattern has no value for '\{name}'")
      }
      {
        value: Steps(notation),
        as_known: { at, least, most, may_rest: !(coverage is Continuous), },
      }
    }
  }
}

///|
/// What a whole line has in it that the methods after it have to know.
priv struct Contents {
  has_effect : Bool
  /// `.room` or `.delay`.
  has_send : Bool
}

///|
fn Parser::contents(self : Parser, node : ResolvedMiniExprNode) -> Contents {
  let mut has_effect = node is Apply(_, Place(_))
  let mut has_send = node
    is Apply(_, Control(Common(ReverbSend | DelaySend), _))
  node.each_child(child => {
    let { contents, .. } = self.expressions[child.0]
    has_effect = has_effect || contents.has_effect
    has_send = has_send || contents.has_send
  })
  { has_effect, has_send, }
}

///|
fn Parser::check_effect(
  self : Parser,
  child : ExprId,
  call : PlaceCall[WrittenValue],
) -> Unit raise SourceProblem {
  let { name, span: { start: at, .. }, .. } = call
  let { sounds, contents, .. } = self.expressions[child.0]
  for sound in sounds {
    if self.names_input(sound, name) {
      raise Mistake(
        at,
        "'\{name}' is an input of '\{sound.name()}' and also a sound that can follow it; give one of them another name",
      )
    }
  }
  guard !contents.has_send else {
    raise Mistake(
      at,
      "'\{name}' cannot follow .room or .delay yet; leave them out, or give them to a pattern of its own",
    )
  }
}

///|
/// Whether `changed`, which was built from `base`, does more to it than to move or change
/// its notes. An effect in `base` then cannot give both.
fn Parser::sounds_apart(self : Parser, base : ExprId, changed : ExprId) -> Bool {
  let seen : @set.Set[ExprId] = @set.Set([])
  fn differs(id : ExprId) -> Bool {
    guard id != base && seen.insert_and_check(id) else { return false }
    match self.expressions[id.0].node {
      Apply(_, Place(_) | Jux(_)) => true
      Apply(_, Control(Common(key), _)) if key.is_about_sound() => true
      Apply(child, Every(_, branch)) => differs(child) || differs(branch)
      Apply(child, _) | Instruments(child, _) => differs(child)
      Stack(children, ..) => children.any(differs)
      Reference(_) | Sounds(_) | Notes(_) | Chords(_) | Silence => false
    }
  }
  differs(changed)
}

///|
/// The pattern of a copy (`.off`, `.superimpose`) beside what it copies.
fn Parser::beside(
  self : Parser,
  span : MiniSpan,
  dot : Int32,
  original : ExprId,
  copy : ExprId,
) -> ExprId {
  let sides = if self.expressions[original.0].contents.has_effect &&
    !self.sounds_apart(original, copy) {
    Sides::Joined
  } else {
    Apart
  }
  self.append_expression(span, dot~, Stack([original, copy], sides~))
}

///|
/// An effect of a score, once for each way in which it is used.
priv struct WrittenPlace {
  id : @identity.EffectId
  call : PlaceCall[GivenValue]
  readers : ReadOnlyArray[Int32]
  into : Int32
  section : Int32
  /// The marks on the routes, the last in the text first.
  ways : Array[Int32]
  mut has_lowpass : Bool
  mut has_highpass : Bool
}

///|
/// What the effects in it stand in.
#derive(Eq, Hash)
priv enum Side {
  /// A branch of a stack in the text.
  Branch(ExprId, Int32)
  /// A side of the `.jux` at this word.
  Ear(Int32, Int32)
}

///|
priv struct PlaceTable {
  written : Array[WrittenPlace]
  /// By what writes it and what it stands in, its number.
  numbers : Map[(@identity.SourceAtomId, Int32), Int32]
  /// How many each call has.
  counts : Map[@identity.SourceAtomId, Int32]
  sides : Map[(Int32, Side), Int32]
  mut contexts : Int32
  mut section : Int32
  /// The words that pan to each side.
  pans : FixedArray[Int32]
}

///|
fn PlaceTable::PlaceTable() -> PlaceTable {
  {
    written: [],
    numbers: Map([]),
    counts: Map([]),
    sides: Map([]),
    contexts: 0,
    section: 0,
    pans: [0, 0],
  }
}

///|
/// `sections` has the section of each part.
fn PlaceTable::finish(
  self : PlaceTable,
  sections : Array[Int32],
) -> @compiled.Places {
  let written = self.written.map(place => {
    let { id, call, readers, into, section, ways, has_lowpass, has_highpass, } = place
    // Routes are written from the end of the text on.
    let ways = ReadOnlyArray::from_array(ways.rev())
    @compiled.Place::{
      id,
      effect: call.effect,
      values: ReadOnlyArray::from_array(call.values.map(it => it.as_known)),
      readers,
      ways,
      has_lowpass,
      has_highpass,
      at: call.span.start,
      into,
      section,
    }
  })
  {
    written: ReadOnlyArray::from_array(written),
    sections: ReadOnlyArray::from_array(sections),
  }
}

///|
/// What no other section stands in, as each has effects of its own.
fn PlaceTable::enter(self : PlaceTable, section : Int32) -> Int32 {
  self.section = section
  self.contexts += 1
  self.contexts
}

///|
fn PlaceTable::side(self : PlaceTable, context : Int32, side : Side) -> Int32 {
  self.sides.get_or_init((context, side), () => {
    self.contexts += 1
    self.contexts
  })
}

///|
/// How many can run in time, if all of them sound at once.
const PLACE_LIMIT : Int32 = 64

///|
/// The number of the effect that `call`, which is known as `atom`, writes. An effect plays into one
/// thing, `into`.
fn PlaceTable::number(
  self : PlaceTable,
  atom : @identity.SourceAtomId,
  call : PlaceCall[GivenValue],
  readers : ReadOnlyArray[Int32],
  context : Int32,
  into : Int32,
) -> Int32 raise SourceProblem {
  if self.numbers.get((atom, context)) is Some(number) {
    guard self.written[number].into == into else {
      let outer = if into < 0 { self.written[number].into } else { into }
      raise Mistake(
        self.written[outer].call.span.start,
        "'\{call.name}' would play into this only in some cycles; write this for all cycles, or before '\{call.name}'",
      )
    }
    return number
  }
  let number = self.written.length()
  guard number < PLACE_LIMIT else {
    raise Mistake(
      call.span.start,
      "a score can have \{PLACE_LIMIT} sounds after patterns, with the patterns that names stand for written out",
    )
  }
  self.numbers[(atom, context)] = number
  let nth = self.counts.get(atom).unwrap_or(0)
  self.counts[atom] = nth + 1
  self.written.push({
    id: { call: atom, nth, },
    call,
    readers,
    into,
    section: self.section,
    ways: [],
    has_lowpass: false,
    has_highpass: false,
  })
  number
}

///|
/// The mark at `link` is a way to the effect `number`.
fn PlaceTable::add_way(
  self : PlaceTable,
  words : FixedArray[Int32],
  number : Int32,
  link : Int32,
) -> Unit {
  let place = self.written[number]
  place.ways.push(link)
  place.has_lowpass = place.has_lowpass ||
    @build.mark_sets(words, link, [LowpassCutoff, LowpassResonance])
  place.has_highpass = place.has_highpass ||
    @build.mark_sets(words, link, [HighpassCutoff, HighpassResonance])
}
