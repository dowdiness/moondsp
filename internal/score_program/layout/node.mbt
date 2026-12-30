// The numbers by which a score has the operations. `ScoreWriter` of `song` writes them.

///|
pub const TAG_SILENCE : Int32 = 0

///|
pub const TAG_NOTE : Int32 = 3

///|
pub const TAG_CHORD : Int32 = 4

///|
pub const TAG_VOICE : Int32 = 5

///|
pub const TAG_NUMBER : Int32 = 7

///|
pub const TAG_SLICE_INDEX : Int32 = 8

///|
pub const TAG_SIGNAL : Int32 = 9

///|
pub const TAG_FRAME : Int32 = 10

///|
pub const TAG_REFERENCE : Int32 = 11

///|
pub const TAG_STACK : Int32 = 12

///|
pub const TAG_SEQUENCE : Int32 = 13

///|
pub const TAG_WEIGHTED : Int32 = 14

///|
pub const TAG_FAST : Int32 = 15

///|
pub const TAG_SLOW : Int32 = 16

///|
pub const TAG_REV : Int32 = 17

///|
pub const TAG_EUCLID : Int32 = 18

///|
pub const TAG_DEGRADE : Int32 = 19

///|
pub const TAG_EVERY : Int32 = 20

///|
pub const TAG_JUX : Int32 = 21

///|
pub const TAG_INSTRUMENTS : Int32 = 22

///|
pub const TAG_SLICE : Int32 = 23

///|
pub const TAG_CONTROL : Int32 = 25

///|
pub const TAG_ITER : Int32 = 26

///|
pub const TAG_PLY : Int32 = 27

///|
pub const TAG_LOOP_CYCLE : Int32 = 28

///|
pub const TAG_SCRAMBLE : Int32 = 29

///|
pub const TAG_SHIFT : Int32 = 30

///|
/// What a node of a score does. No case has a payload, since wasm-gc would allocate it at
/// each read. `Node` has a method for each value.
#derive(Eq, Debug)
pub(all) enum Operation {
  Silence
  /// A sound, by `@palette.Sound::code`, at a pitch.
  Note
  /// A sound at several MIDI pitches.
  Chord
  /// A sound that takes the place of another.
  Voice
  Number
  SliceIndex
  Signal
  Frame
  Reference
  Stack
  Sequence
  Weighted
  Fast
  Slow
  Rev
  Euclid
  Degrade
  Every
  Jux
  Instruments
  Slice
  Control
  Iter
  Ply
  LoopCycle
  Scramble
  Shift
  /// A number that no score has.
  Unknown
}

///|
pub fn Operation::code(self : Operation) -> Int32 {
  match self {
    Silence => TAG_SILENCE
    Note => TAG_NOTE
    Chord => TAG_CHORD
    Voice => TAG_VOICE
    Number => TAG_NUMBER
    SliceIndex => TAG_SLICE_INDEX
    Signal => TAG_SIGNAL
    Frame => TAG_FRAME
    Reference => TAG_REFERENCE
    Stack => TAG_STACK
    Sequence => TAG_SEQUENCE
    Weighted => TAG_WEIGHTED
    Fast => TAG_FAST
    Slow => TAG_SLOW
    Rev => TAG_REV
    Euclid => TAG_EUCLID
    Degrade => TAG_DEGRADE
    Every => TAG_EVERY
    Jux => TAG_JUX
    Instruments => TAG_INSTRUMENTS
    Slice => TAG_SLICE
    Control => TAG_CONTROL
    Iter => TAG_ITER
    Ply => TAG_PLY
    LoopCycle => TAG_LOOP_CYCLE
    Scramble => TAG_SCRAMBLE
    Shift => TAG_SHIFT
    Unknown => abort("no score has this")
  }
}

///|
/// By their numbers. Looking one up is faster on wasm-gc than a `match` on the number.
let operations : FixedArray[Operation] = {
  let by_code = FixedArray::make(31, Operation::Unknown)
  for
    operation in [
      Operation::Silence,
      Note,
      Chord,
      Voice,
      Number,
      SliceIndex,
      Signal,
      Frame,
      Reference,
      Stack,
      Sequence,
      Weighted,
      Fast,
      Slow,
      Rev,
      Euclid,
      Degrade,
      Every,
      Jux,
      Instruments,
      Slice,
      Control,
      Iter,
      Ply,
      LoopCycle,
      Scramble,
      Shift,
    ] {
    by_code[operation.code()] = operation
  }
  by_code
}

///|
pub fn Operation::of_code(code : Int32) -> Operation {
  operations[code]
}

///|
/// Where a score has an operation, as `NodeRecord` writes it. The values say what is played, and members of two scores are
/// compared by them. The source words say where it was written, or what it was measured to
/// cost, and nothing that is heard.
#derive(Eq, Hash)
pub(all) struct Node(Int32)

///|
#inline
pub fn Node::operation(self : Node, image : ScoreImage) -> Operation {
  operations[image[self.0]]
}

///|
#inline
pub fn Node::child_count(self : Node, image : ScoreImage) -> Int32 {
  image[self.0 + 1]
}

///|
#inline
pub fn Node::child(self : Node, image : ScoreImage, i : Int32) -> Node {
  Node(image[self.0 + 4 + i])
}

///|
#inline
fn Node::value_count(self : Node, image : ScoreImage) -> Int32 {
  image[self.0 + 2]
}

///|
/// Where its values are, if it has `children`.
#inline
fn Node::values(self : Node, children~ : Int32) -> Int32 {
  self.0 + 4 + children
}

///|
/// All of its values, for the compiler.
pub fn Node::value_words(self : Node, image : ScoreImage) -> Array[Int32] {
  let start = self.values(children=self.child_count(image))
  Array::makei(self.value_count(image), i => image[start + i])
}

///|
#inline
fn Node::source(self : Node, image : ScoreImage) -> Int32 {
  self.values(children=self.child_count(image)) + self.value_count(image)
}

// What sounds.

///|
/// Of a `Note`, a `Chord` or a `Voice`, by `@palette.Sound::code`.
pub fn Node::sound(self : Node, image : ScoreImage) -> Int32 {
  image[self.values(children=0)]
}

///|
pub fn Node::pitch(self : Node, image : ScoreImage) -> Double {
  image.double(self.values(children=0) + 1)
}

///|
pub fn Node::tone_count(self : Node, image : ScoreImage) -> Int32 {
  self.value_count(image) - 1
}

///|
pub fn Node::chord_pitch(
  self : Node,
  image : ScoreImage,
  tone : Int32,
) -> Double {
  image[self.values(children=0) + 1 + tone].to_double()
}

///|
pub fn Node::slice_count(self : Node, image : ScoreImage) -> Int32 {
  image[self.values(children=0)]
}

///|
pub fn Node::slice_index(self : Node, image : ScoreImage) -> Int32 {
  image[self.values(children=0) + 1]
}

///|
/// The serial of the atom of source that a note, a chord or a signal is written as.
pub fn Node::source_atom(self : Node, image : ScoreImage) -> Int64 {
  image.long(self.source(image))
}

///|
pub fn Node::has_source(self : Node, image : ScoreImage) -> Bool {
  image[self.0 + 3] != 0
}

///|
pub fn Node::source_frame(self : Node, image : ScoreImage) -> Int64 {
  image.long(self.values(children=1))
}

///|
/// Whether the notes of a frame come again after `source_period`.
pub fn Node::has_source_period(self : Node, image : ScoreImage) -> Bool {
  image[self.0 + 3] == 4
}

///|
pub fn Node::source_period(self : Node, image : ScoreImage) -> Int64 {
  image.long(self.values(children=1) + 2)
}

///|
/// Of a reference: its own serial, that of its binding and that of its definition.
pub fn Node::reference_serial(
  self : Node,
  image : ScoreImage,
  i : Int32,
) -> Int64 {
  image.long(self.values(children=1) + 2 * i)
}

// Steps, of a `Sequence`, a `Weighted` or a `Euclid`.

///|
pub fn Node::step_count(self : Node, image : ScoreImage) -> Int32 {
  if self.operation(image) is Euclid {
    self.value_count(image)
  } else {
    self.child_count(image)
  }
}

///|
pub fn Node::step_ends(self : Node, image : ScoreImage) -> StepEnds {
  StepEnds(
    if self.operation(image) is Weighted {
      self.values(children=self.child_count(image))
    } else {
      0
    },
  )
}

///|
/// Where a score has the end of each step, as the sum of the weights up to it, or 0 if
/// every step has the weight 1.
pub(all) struct StepEnds(Int32)

///|
#inline
pub fn StepEnds::end(
  self : StepEnds,
  image : ScoreImage,
  step : Int32,
) -> Int32 {
  if self.0 == 0 {
    step + 1
  } else {
    image[self.0 + step]
  }
}

///|
#inline
pub fn StepEnds::start(
  self : StepEnds,
  image : ScoreImage,
  step : Int32,
) -> Int32 {
  if step == 0 {
    0
  } else {
    self.end(image, step - 1)
  }
}

///|
/// What plays in a step. Only those of a `Euclid` can be empty. Its other steps have one
/// child in common.
pub fn Node::child_at_step(
  self : Node,
  image : ScoreImage,
  step : Int32,
) -> Node? {
  if !(self.operation(image) is Euclid) {
    Some(self.child(image, step))
  } else if image[self.values(children=1) + step] != 0 {
    Some(self.child(image, 0))
  } else {
    None
  }
}

// Time.

///|
/// How many cycles of the child go by in one, over `rate_den`. A `Slow` has the
/// reciprocal of its written rate.
pub fn Node::rate_num(self : Node, image : ScoreImage) -> Int64 {
  let rate = self.values(children=1)
  image.long(if self.operation(image) is Slow { rate + 2 } else { rate })
}

///|
pub fn Node::rate_den(self : Node, image : ScoreImage) -> Int64 {
  let rate = self.values(children=1)
  image.long(if self.operation(image) is Slow { rate } else { rate + 2 })
}

///|
/// How many cycles later a `Shift` plays its child, over `shift_den`.
pub fn Node::shift_num(self : Node, image : ScoreImage) -> Int64 {
  image.long(self.values(children=1))
}

///|
pub fn Node::shift_den(self : Node, image : ScoreImage) -> Int64 {
  image.long(self.values(children=1) + 2)
}

///|
/// Into how many pieces an `Iter` cuts each cycle.
pub fn Node::iter_pieces(self : Node, image : ScoreImage) -> Int64 {
  image[self.values(children=1)].to_int64()
}

///|
/// How often a `Ply` plays each note.
pub fn Node::ply_copies(self : Node, image : ScoreImage) -> Int32 {
  image[self.values(children=1)]
}

///|
/// The first cycle that a `LoopCycle` plays.
pub fn Node::loop_start(self : Node, image : ScoreImage) -> Int64 {
  image[self.values(children=1)].to_int64()
}

///|
/// How many cycles it plays before it starts again.
pub fn Node::loop_length(self : Node, image : ScoreImage) -> Int64 {
  image[self.values(children=1) + 1].to_int64()
}

///|
/// Into how many slots a `Scramble` cuts each cycle.
pub fn Node::scramble_slots(self : Node, image : ScoreImage) -> Int32 {
  image[self.values(children=1)]
}

///|
pub fn Node::scramble_seed(self : Node, image : ScoreImage) -> Int32 {
  image[self.values(children=1) + 1]
}

///|
/// Of 2^53, below which a drawn number makes a slot jump.
pub fn Node::scramble_threshold(self : Node, image : ScoreImage) -> UInt64 {
  image.long(self.values(children=1) + 2).reinterpret_as_uint64()
}

///|
pub fn Node::degrade_seed(self : Node, image : ScoreImage) -> Int32 {
  image[self.values(children=1)]
}

///|
/// Of 2^53, below which a drawn number leaves out a note.
pub fn Node::degrade_threshold(self : Node, image : ScoreImage) -> UInt64 {
  image.long(self.values(children=1) + 1).reinterpret_as_uint64()
}

///|
/// Of an `Every`, how many cycles go by from one changed cycle to the next.
pub fn Node::every_period(self : Node, image : ScoreImage) -> Int64 {
  image[self.values(children=2)].to_int64()
}

// Values of controls.

// The numbers by which a score has the shapes of signals. A ramp rises once.

///|
pub const RAMP = 0

///|
pub const SINE = 1

///|
pub const COSINE = 2

///|
pub const SAW = 3

///|
pub const ISAW = 4

///|
pub const TRI = 5

///|
pub const SQUARE = 6

///|
pub fn Node::number(self : Node, image : ScoreImage) -> Double {
  image.double(self.values(children=0))
}

///|
pub fn Node::signal_shape(self : Node, image : ScoreImage) -> Int32 {
  image[self.values(children=0)]
}

///|
pub fn Node::signal_low(self : Node, image : ScoreImage) -> Double {
  image.double(self.values(children=0) + 1)
}

///|
pub fn Node::signal_high(self : Node, image : ScoreImage) -> Double {
  image.double(self.values(children=0) + 3)
}

///|
pub fn Node::signal_rate_num(self : Node, image : ScoreImage) -> Int64 {
  image.long(self.values(children=0) + 5)
}

///|
pub fn Node::signal_rate_den(self : Node, image : ScoreImage) -> Int64 {
  image.long(self.values(children=0) + 7)
}

///|
/// Whether a `Control` reads its value from a pattern, its second child. Otherwise it has
/// one fixed value.
#inline
pub fn Node::has_provider(self : Node, image : ScoreImage) -> Bool {
  self.child_count(image) == 2
}

///|
#inline
pub fn Node::provider(self : Node, image : ScoreImage) -> Node {
  self.child(image, 1)
}

///|
#inline
pub fn Node::fixed_value(self : Node, image : ScoreImage) -> Double {
  image.double(self.values(children=1))
}

///|
/// What a `Control` sets for the notes of the instrument at `slot`, as
/// `@control.Control::encode` writes it. It has either its one key, or two words with a
/// bit for each instrument that it sets and then their keys in the order of the slots. So
/// the cost does not depend on how many it sets.
pub fn Node::key_for(self : Node, image : ScoreImage, slot : Int32) -> Int32? {
  let keys = if self.has_provider(image) {
    self.values(children=2)
  } else {
    self.values(children=1) + 2
  }
  if self.source(image) == keys + 1 {
    let key = image[keys]
    let owner = @control.Control::encoded_instrument(key)
    return if owner < 0 || owner == slot { Some(key) } else { None }
  }
  guard slot >= 0 && slot < 64 else { return None }
  let set = image.long(keys).reinterpret_as_uint64()
  let bit = 1UL << slot
  guard (set & bit) != 0UL else { return None }
  Some(image[keys + 2 + (set & (bit - 1UL)).popcnt()])
}

///|
/// Below 0 in the word of `provider_reads`: a value in the provider rises once with the
/// age of a note.
const IS_ONE_SHOT : Int32 = -2147483648

///|
/// What the compiler measured that the provider costs to read, and whether it needs the
/// age of the note, in one word.
#inline
fn provider_word(reads : Int32, is_one_shot~ : Bool) -> Int32 {
  let reads = reads & 0x7fffffff
  if is_one_shot {
    reads | IS_ONE_SHOT
  } else {
    reads
  }
}

///|
/// The most reads that its provider costs. A fixed value costs none.
pub fn Node::provider_reads(self : Node, image : ScoreImage) -> Int32 {
  if self.has_provider(image) {
    image[self.source(image)] & 0x7fffffff
  } else {
    0
  }
}

///|
#inline
pub fn Node::is_one_shot(self : Node, image : ScoreImage) -> Bool {
  self.has_provider(image) && image[self.source(image)] < 0
}

///|
pub fn Node::set_provider_reads(
  self : Node,
  image : ScoreImage,
  reads : Int32,
) -> Unit {
  image.0[self.source(image)] = provider_word(
    reads,
    is_one_shot=self.is_one_shot(image),
  )
}
