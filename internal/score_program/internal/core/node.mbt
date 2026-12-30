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
fn Operation::code(self : Operation) -> Int32 {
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
/// Where a score has an operation: its number, how many children, value words and source
/// words it has, and then these. The values say what is played, so that a member of an edited
/// score can be found that goes on. The source words say where it was written, what it was
/// measured to cost, or where else the score has something.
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
fn Node::pitch(self : Node, image : ScoreImage) -> Double {
  image.double(self.values(children=0) + 1)
}

///|
pub fn Node::tone_count(self : Node, image : ScoreImage) -> Int32 {
  self.value_count(image) - 1
}

///|
fn Node::chord_pitch(self : Node, image : ScoreImage, tone : Int32) -> Double {
  image[self.values(children=0) + 1 + tone].to_double()
}

///|
fn Node::slice_count(self : Node, image : ScoreImage) -> Int32 {
  image[self.values(children=0)]
}

///|
fn Node::slice_index(self : Node, image : ScoreImage) -> Int32 {
  image[self.values(children=0) + 1]
}

///|
/// The serial of the atom of source that a note, a chord or a signal is written as.
fn Node::source_atom(self : Node, image : ScoreImage) -> Int64 {
  image.long(self.source(image))
}

///|
fn Node::has_source(self : Node, image : ScoreImage) -> Bool {
  image[self.0 + 3] != 0
}

///|
fn Node::source_frame(self : Node, image : ScoreImage) -> Int64 {
  image.long(self.values(children=1))
}

///|
/// Whether the notes of a frame come again after `source_period`.
fn Node::has_source_period(self : Node, image : ScoreImage) -> Bool {
  image[self.0 + 3] == 4
}

///|
fn Node::source_period(self : Node, image : ScoreImage) -> Int64 {
  image.long(self.values(children=1) + 2)
}

///|
/// Of a reference: its own serial, that of its binding and that of its definition.
fn Node::reference_serial(self : Node, image : ScoreImage, i : Int32) -> Int64 {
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
fn Node::child_at_step(self : Node, image : ScoreImage, step : Int32) -> Node? {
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
/// How many slots further `slot` of `cycle` reads.
fn Node::scramble_offset(
  self : Node,
  image : ScoreImage,
  cycle : Int64,
  slot : Int32,
) -> Int64 {
  let values = self.values(children=1)
  let seed = image[values + 1]
  let slot = slot.to_int64()
  let draw = 2L * slot
  @clock_grid.scramble_offset(
    slot~,
    slots=image[values].to_int64(),
    threshold=image.long(values + 2).reinterpret_as_uint64(),
    jump_draw=@random.draw_pair_u53(seed~, first=cycle, second=draw),
    target_draw=@random.draw_pair_u53(seed~, first=cycle, second=draw + 1L),
  )
}

///|
/// Whether a `Degrade` leaves out the note that starts at `start`.
fn Node::drops(self : Node, image : ScoreImage, start : Position) -> Bool {
  let values = self.values(children=1)
  @random.draw_pair_u53(
    seed=image[values],
    first=start.numerator(),
    second=start.den,
  ) <
  image.long(values + 1).reinterpret_as_uint64()
}

///|
/// Which child an `Every` plays in `cycle`: 1, the changed one, in each cycle that its
/// period divides.
fn Node::branch_in_cycle(
  self : Node,
  image : ScoreImage,
  cycle : Int64,
) -> Int32 {
  let period = image[self.values(children=2)].to_int64()
  if cycle % period == 0L {
    1
  } else {
    0
  }
}

///|
/// The one source word of a `Jux` that has effects in it. The routes say then on which side
/// each effect or note is, as `.pan` after it does.
pub const JUX_ON_ROUTES : Int32 = 1

///|
fn Node::pans_by_itself(self : Node, image : ScoreImage) -> Bool {
  !self.has_source(image)
}

// Values of controls.

///|
fn Node::number(self : Node, image : ScoreImage) -> Double {
  image.double(self.values(children=0))
}

///|
fn Node::signal_shape(self : Node, image : ScoreImage) -> Int32 {
  image[self.values(children=0)]
}

///|
fn Node::signal_low(self : Node, image : ScoreImage) -> Double {
  image.double(self.values(children=0) + 1)
}

///|
fn Node::signal_high(self : Node, image : ScoreImage) -> Double {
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
fn Node::fixed_value(self : Node, image : ScoreImage) -> Double {
  image.double(self.values(children=1))
}

///|
/// Whether a `Control` sets something for notes. One that does not is a value in the
/// brackets of an effect.
pub fn Node::is_read_by_notes(self : Node, image : ScoreImage) -> Bool {
  self.value_count(image) != 0
}

///|
/// What a `Control` sets for the notes of the instrument at `slot`, as
/// `@control.Control::encode` writes it. It has either its one key, or two words with a
/// bit for each instrument that it sets and then their keys in the order of the slots. So
/// the cost does not depend on how many it sets.
fn Node::key_for(self : Node, image : ScoreImage, slot : Int32) -> Int32? {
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
pub fn provider_word(reads : Int32, is_one_shot~ : Bool) -> Int32 {
  let reads = reads & 0x7fffffff
  if is_one_shot {
    reads | IS_ONE_SHOT
  } else {
    reads
  }
}

///|
/// The most reads that its provider costs. A fixed value costs none.
fn Node::provider_reads(self : Node, image : ScoreImage) -> Int32 {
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
