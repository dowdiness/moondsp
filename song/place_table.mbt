///|
/// An effect of a score, once for each way in which it is used.
priv struct WrittenPlace {
  id : @identity.EffectId
  call : PlacedEffect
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
  Branch(Int32, Int32)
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
      at: call.at,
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
  call : PlacedEffect,
  readers : ReadOnlyArray[Int32],
  context : Int32,
  into : Int32,
) -> Int32 raise SongProblem {
  if self.numbers.get((atom, context)) is Some(number) {
    guard self.written[number].into == into else {
      let outer = if into < 0 { self.written[number].into } else { into }
      raise Invalid(
        Some(self.written[outer].call.at),
        "'\{call.name}' would play into this only in some cycles; write this for all cycles, or before '\{call.name}'",
      )
    }
    return number
  }
  let number = self.written.length()
  guard number < PLACE_LIMIT else {
    raise Invalid(
      Some(call.at),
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
    @build.way_sets(words, link, [LowpassCutoff, LowpassResonance])
  place.has_highpass = place.has_highpass ||
    @build.way_sets(words, link, [HighpassCutoff, HighpassResonance])
}
