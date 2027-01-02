///|
/// An effect of a score, once for each way in which it is used.
priv struct EffectUse {
  id : @identity.EffectId
  call : EffectCall
  readers : ReadOnlyArray[Int32?]
  plays_into : Int32?
  section : Int32
  /// The marks on the routes, the last in the text first.
  marks : Array[Int32]
  mut has_lowpass : Bool
  mut has_highpass : Bool
  mut hears_room : Bool
  mut hears_delay : Bool
}

///|
/// What the effects in it stand in.
#derive(Eq, Hash)
priv enum Side {
  /// A branch of a stack in the text.
  Branch(Int32, Int32)
  /// A side of this `.jux`.
  Ear(@layout.Node, Int32)
  /// A step of a sequence.
  Step(Int32)
}

///|
priv struct EffectTable {
  written : Array[EffectUse]
  /// By what writes it and what it stands in, its number.
  numbers : Map[(@identity.SourceAtomId, Int32?), Int32]
  /// How many each call has.
  counts : Map[@identity.SourceAtomId, Int32]
  sides : Map[(Int32?, Side), Int32]
  mut contexts : Int32
  mut section : Int32
}

///|
fn EffectTable::EffectTable() -> EffectTable {
  {
    written: [],
    numbers: Map([]),
    counts: Map([]),
    sides: Map([]),
    contexts: 0,
    section: 0,
  }
}

///|
/// `sections` has the section of each part.
fn EffectTable::finish(
  self : EffectTable,
  sections : Array[Int32],
) -> @compiled.WrittenEffects {
  let written = self.written.map(use_ => {
    let {
      id,
      call,
      readers,
      plays_into,
      section,
      marks,
      has_lowpass,
      has_highpass,
      hears_room,
      hears_delay,
    } = use_
    // Routes are written from the end of the text on.
    let marks = ReadOnlyArray::from_array(marks.rev())
    @compiled.WrittenEffect::{
      id,
      effect: call.effect,
      values: ReadOnlyArray::from_array(call.values.map(it => it.as_known)),
      readers,
      marks,
      has_lowpass,
      has_highpass,
      hears_room,
      hears_delay,
      at: call.at,
      plays_into,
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
fn EffectTable::enter(self : EffectTable, section : Int32) -> Int32 {
  self.section = section
  self.contexts += 1
  self.contexts
}

///|
fn EffectTable::side(
  self : EffectTable,
  context : Int32?,
  side : Side,
) -> Int32 {
  self.sides.get_or_init((context, side), () => {
    self.contexts += 1
    self.contexts
  })
}

///|
/// How many can run in time, if all of them sound at once.
const EFFECT_LIMIT : Int32 = 256

///|
/// The number of the effect that `call`, which is known as `atom`, writes. An effect
/// plays into one thing.
fn EffectTable::number(
  self : EffectTable,
  atom : @identity.SourceAtomId,
  call : EffectCall,
  readers : ReadOnlyArray[Int32?],
  context : Int32?,
  plays_into : Int32?,
) -> Int32 raise SongProblem {
  if self.numbers.get((atom, context)) is Some(number) {
    let before = self.written[number].plays_into
    let outer = if plays_into is None { before } else { plays_into }
    if before != plays_into && outer is Some(outer) {
      raise Invalid(
        Some(self.written[outer].call.at),
        "'\{call.name}' would play into this only in some cycles; write this for all cycles, or before '\{call.name}'",
      )
    }
    return number
  }
  let number = self.written.length()
  guard number < EFFECT_LIMIT else {
    raise Invalid(
      Some(call.at),
      "a score can have \{EFFECT_LIMIT} sounds after patterns, with the patterns that names stand for written out",
    )
  }
  self.numbers[(atom, context)] = number
  let nth = self.counts.get(atom).unwrap_or(0)
  self.counts[atom] = nth + 1
  self.written.push({
    id: { call: atom, nth, },
    call,
    readers,
    plays_into,
    section: self.section,
    marks: [],
    has_lowpass: false,
    has_highpass: false,
    hears_room: false,
    hears_delay: false,
  })
  number
}

///|
/// The effect `number` is reached by the mark at `mark` too.
fn EffectTable::add_mark(
  self : EffectTable,
  image : @layout.ScoreImage,
  number : Int32,
  mark : @layout.RouteStep,
) -> Unit {
  let effect = self.written[number]
  effect.marks.push(mark.0)
  effect.has_lowpass = effect.has_lowpass ||
    @build.mark_sets(image, mark, [LowpassCutoff, LowpassResonance])
  effect.has_highpass = effect.has_highpass ||
    @build.mark_sets(image, mark, [HighpassCutoff, HighpassResonance])
}

///|
/// The control `key` is set before the effect `number`, and after the ones before that.
fn EffectTable::add_control(
  self : EffectTable,
  number : Int32,
  key : @score.ScoreControl,
) -> Unit {
  let effect = self.written[number]
  match key {
    Common(ReverbSend) => effect.hears_room = true
    Common(DelaySend) => effect.hears_delay = true
    _ => ()
  }
}
