///|
/// Single source of truth for the flat Int32 score-image binary ABI shared by
/// the score writer, cost analyzer, query engine, and browser SharedArrayBuffer
/// reader.

///|
pub const HEADER_REPEAT_CEILING : Int32 = 1

///|
pub const HEADER_KIND : Int32 = 14

///|
pub const HEADER_TABLE : Int32 = 15

///|
pub const KIND_LOOP : Int32 = 0

///|
pub const KIND_FINITE_SONG : Int32 = 1

///|
pub const KIND_REPEATING_SONG : Int32 = 2

///|
pub const TABLE_OCCURRENCE_COUNT : Int32 = 4

///|
pub const TAG_SILENCE : Int32 = 0

///|
/// A sound, by `@palette.Sound::code`, at a pitch.
pub const TAG_NOTE : Int32 = 3

///|
/// A sound, by code, at several MIDI pitches.
pub const TAG_CHORD : Int32 = 4

///|
/// A sound, by code, that takes the place of another.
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
/// The one value word of a `TAG_JUX` that has effects in it. The routes say then on which
/// side each effect or note is, as `.pan` after it does.
pub const JUX_ON_ROUTES : Int32 = 1

///|
/// Offsets from the start of a node, after its four header words and its
/// edges. A number and a signal do not say which control they are for.
pub const NUMBER_VALUE : Int32 = 4

///|
pub const SIGNAL_SHAPE : Int32 = 4

///|
pub const SIGNAL_LOW : Int32 = 5

///|
pub const SIGNAL_HIGH : Int32 = 7

///|
pub const SIGNAL_RATE_NUM : Int32 = 9

///|
pub const SIGNAL_RATE_DEN : Int32 = 11

///|
pub const SIGNAL_ATOM : Int32 = 13

///|
/// Inline fixed value of a 1-edge `TAG_CONTROL` node (no provider in the image).
pub const CONTROL_VALUE : Int32 = 5

///|
/// What a 1-edge fixed `TAG_CONTROL` sets, up to its last value word. See `sets_key`.
pub const CONTROL_FIXED_KEYS : Int32 = 7

///|
/// Provider edge of a 2-edge `TAG_CONTROL` node.
pub const CONTROL_PROVIDER : Int32 = 5

///|
/// What a 2-edge `TAG_CONTROL` sets. `control_work` follows it. See `sets_key`.
pub const CONTROL_KEYS : Int32 = 6

///|
/// Whether a `TAG_CONTROL` node with `arity` edges reads a provider node
/// (2 edges) rather than an inline fixed value (1 edge).
#inline
pub fn control_has_provider(arity : Int32) -> Bool {
  arity == 2
}

///|
/// Start of the key table for the `TAG_CONTROL` at `op`.
#inline
fn control_keys(w : FixedArray[Int32], op : Int32) -> Int32 {
  op +
  (if control_has_provider(w[op + 1]) {
    CONTROL_KEYS
  } else {
    CONTROL_FIXED_KEYS
  })
}

///|
/// Inline constant value of a 1-edge `TAG_CONTROL` at `op`.
#inline
fn control_fixed_value(w : FixedArray[Int32], op : Int32) -> Double {
  score_i64(w, op + CONTROL_VALUE).reinterpret_as_double()
}

///|
/// Sign bit of the 2-edge `TAG_CONTROL` metadata word, set at compile time when
/// the provider tree contains any one-shot `RAMP` signal.
const CONTROL_WORK_RAMP_BIT : Int32 = -2147483648

///|
/// Where a 2-edge `TAG_CONTROL` at `op` keeps the cost of reading its provider
/// (and the compile-time `has_ramp` flag in the sign bit), after its `size`
/// value words.
#inline
pub fn control_work(op : Int32, size : Int32) -> Int32 {
  op + CONTROL_KEYS + size
}

///|
/// Pack a 2-edge `TAG_CONTROL` provider lookup cost and compile-time `has_ramp`
/// flag into its single metadata word without growing the image.
#inline
pub fn encode_control_work(work : Int32, has_ramp~ : Bool) -> Int32 {
  let masked = work & 0x7fffffff
  if has_ramp {
    masked | CONTROL_WORK_RAMP_BIT
  } else {
    masked
  }
}

///|
/// Provider lookup cost stored in a 2-edge `TAG_CONTROL` metadata word.
#inline
pub fn control_work_cost(word : Int32) -> Int32 {
  word & 0x7fffffff
}

///|
/// Whether a 2-edge `TAG_CONTROL` provider tree contains a one-shot `RAMP`
/// signal, precomputed at compile time in the metadata word's sign bit.
#inline
pub fn control_work_has_ramp(word : Int32) -> Bool {
  word < 0
}
