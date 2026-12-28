// A sound of the text that a score writes after a phrase, as `.echo(0.3)`
// (docs/plans/2026-12-28-sounds-after-a-phrase.md).

///|
/// One written effect with the values in its brackets.
priv struct PlaceCall {
  name : String
  /// Its number among the effects of the catalog.
  effect : Int32
  /// Each with where it is written.
  values : ReadOnlyArray[(Double, Int32)]
  at : Int32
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
) -> PlaceCall? raise SourceProblem {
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
  let values : Array[(Double, Int32)] = []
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
            [only] => "'\{name}' takes one value: \{only}"
            all => "'\{name}' takes \{all.length()} values: \{all.join(", ")}"
          },
        )
      }
      guard value is Number(number) else {
        raise Mistake(
          at,
          "'\{effect.inputs[values.length()]}' of '\{name}' has to be one number; after a pattern, no pattern or signal can change it yet",
        )
      }
      values.push((number, at))
      self.skip_whitespace()
      if self.at_end() || self.input[self.pos] != ',' {
        break
      }
      self.pos += 1
    }
  }
  self.expect_close_paren(open_at)
  guard values.length() >= effect.needed else {
    raise Mistake(
      method_start,
      "'\{name}' needs a value for '\{effect.inputs[values.length()]}'",
    )
  }
  Some({
    name,
    effect: number,
    values: ReadOnlyArray::from_array(values),
    at: method_start,
  })
}

///|
/// Whether a control is about sound, not about notes. After an effect it is about the
/// whole.
fn is_about_sound(key : @control.Control) -> Bool {
  key
  is (Gain
  | Pan
  | LowpassCutoff
  | LowpassResonance
  | HighpassCutoff
  | HighpassResonance
  | ReverbSend
  | DelaySend
  | Duck)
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
  call : PlaceCall,
) -> Unit raise SourceProblem {
  let { name, at, .. } = call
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
/// What is about sound cannot follow an effect yet: it would be about the whole.
fn Parser::check_after_effect(
  self : Parser,
  child : ExprId,
  at : Int32,
) -> Unit raise SourceProblem {
  guard self.expressions[child.0].contents.has_effect else { return }
  let end = for i = at {
    if i < self.input.length() &&
      self.input[i] is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '_') {
      continue i + 1
    }
    break i
  }
  raise Mistake(
    at,
    ".\{self.input[at:end]} after a sound of the text would be about the whole, tail included, which is not possible yet; write it before that sound",
  )
}

///|
/// Whether `changed`, which was built from `base`, is more than notes at other times:
/// something in between is about sound.
fn Parser::changes_sound(
  self : Parser,
  base : ExprId,
  changed : ExprId,
) -> Bool {
  let seen : @set.Set[ExprId] = @set.Set([])
  fn changes(id : ExprId) -> Bool {
    guard id != base && seen.insert_and_check(id) else { return false }
    match self.expressions[id.0].node {
      Apply(_, Place(_) | Jux(_)) => true
      Apply(_, Control(Common(key), _)) if is_about_sound(key) => true
      Apply(child, Every(_, branch)) => changes(child) || changes(branch)
      Apply(child, _) | Instruments(child, _) => changes(child)
      Stack(children) => children.any(changes)
      Reference(_) | Sounds(_) | Notes(_) | Chords(_) | Silence => false
    }
  }
  changes(changed)
}

///|
/// The pattern of a copy (`.off`, `.superimpose`) beside what it copies. If the copy is
/// only more notes, they go to the effects that are there.
fn Parser::beside(
  self : Parser,
  span : MiniSpan,
  original : ExprId,
  copy : ExprId,
) -> ExprId {
  let both = self.append_expression(span, Stack([original, copy]))
  if self.expressions[original.0].contents.has_effect &&
    !self.changes_sound(original, copy) {
    self.joined.push(both)
  }
  both
}

///|
/// Each written effect of a score once for each way in which it is used.
priv struct PlaceTable {
  written : Array[@compiled.Place]
  /// By where it is written and what it stands in, its number.
  numbers : Map[(ExprId, Int32), Int32]
  /// What a branch of a stack stands in: what the stack does, and which one it is.
  branches : Map[(Int32, ExprId, Int32), Int32]
  mut contexts : Int32
  mut section : Int32
}

///|
fn PlaceTable::PlaceTable() -> PlaceTable {
  { written: [], numbers: Map([]), branches: Map([]), contexts: 0, section: 0, }
}

///|
/// `sections` has the section of each part.
fn PlaceTable::finish(
  self : PlaceTable,
  sections : Array[Int32],
) -> @compiled.Places {
  if self.written.is_empty() {
    @compiled.no_places
  } else {
    {
      written: ReadOnlyArray::from_array(self.written),
      sections: ReadOnlyArray::from_array(sections),
    }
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
fn PlaceTable::branch(
  self : PlaceTable,
  context : Int32,
  stack : ExprId,
  index : Int32,
) -> Int32 {
  self.branches.get_or_init((context, stack, index), () => {
    self.contexts += 1
    self.contexts
  })
}

///|
/// How many can run in time, if all of them sound at once.
const PLACE_LIMIT : Int32 = 64

///|
/// The number of the effect that `call` writes at `site`. An effect plays into one
/// thing, `into`.
fn PlaceTable::number(
  self : PlaceTable,
  site : ExprId,
  call : PlaceCall,
  context : Int32,
  into : Int32,
) -> Int32 raise SourceProblem {
  if self.numbers.get((site, context)) is Some(number) {
    guard self.written[number].into == into else {
      let outer = if into < 0 { self.written[number].into } else { into }
      raise Mistake(
        self.written[outer].at,
        "'\{call.name}' would play into this only in some cycles; write this for all cycles, or before '\{call.name}'",
      )
    }
    return number
  }
  let number = self.written.length()
  guard number < PLACE_LIMIT else {
    raise Mistake(
      call.at,
      "a score can have \{PLACE_LIMIT} sounds after patterns, with the patterns that names stand for written out",
    )
  }
  self.numbers[(site, context)] = number
  self.written.push({
    effect: call.effect,
    values: call.values,
    at: call.at,
    into,
    section: self.section,
  })
  number
}
