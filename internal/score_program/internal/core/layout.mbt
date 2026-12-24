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
/// A sound, by `@sound.Sound::code`, at a pitch.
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
pub const TAG_SCALAR : Int32 = 24

///|
pub const TAG_CONTROL : Int32 = 25

///|
pub const TAG_ITER : Int32 = 26

///|
pub const TAG_PLY : Int32 = 27

///|
pub const TAG_LOOP_CYCLE : Int32 = 28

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
pub const SCALAR_VALUE : Int32 = 5

///|
/// What a scalar sets, up to its last value word. See `sets_key`.
pub const SCALAR_KEYS : Int32 = 7

///|
pub const CONTROL_PROVIDER : Int32 = 5

///|
/// What a control sets. `control_work` follows it. See `sets_key`.
pub const CONTROL_KEYS : Int32 = 6

///|
/// Where the control at `op` keeps the cost of reading its provider, after its
/// `size` value words.
pub fn control_work(op : Int32, size : Int32) -> Int32 {
  op + CONTROL_KEYS + size
}

///|
/// Stands in a table of keys for an instrument that the step leaves alone.
pub const NO_KEY : Int32 = -1

///|
/// The first word of a table of keys that starts at instrument `slot`. No key
/// is negative, so it cannot be one.
pub fn key_table(slot : Int32) -> Int32 {
  -1 - slot
}
