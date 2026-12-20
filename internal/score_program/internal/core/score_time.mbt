///|
pub const DEPTH_LIMIT : Int32 = 64

///|
pub const SCORE_GROWTH : Int64 = 10000000L

///|
pub using @clock_grid {type Position}

///|
using @clock_grid {gcd, compare_slot, rotation}

///|
pub const BUS_MAX : Int64 = 9223372036854775807L

///|
/// Binary image node opcodes shared with the score writer and browser reader.
const TAG_SILENCE : Int32 = 0

///|
const TAG_HIT : Int32 = 1

///|
const TAG_SAMPLE : Int32 = 2

///|
const TAG_NOTE : Int32 = 3

///|
const TAG_CHORD : Int32 = 4

///|
const TAG_INSTRUMENT : Int32 = 5

///|
const TAG_SAMPLE_VOICE : Int32 = 6

///|
const TAG_SLICE_INDEX : Int32 = 8

///|
const TAG_FRAME : Int32 = 10

///|
const TAG_REFERENCE : Int32 = 11

///|
const TAG_STACK : Int32 = 12

///|
const TAG_SEQUENCE : Int32 = 13

///|
const TAG_WEIGHTED : Int32 = 14

///|
const TAG_FAST : Int32 = 15

///|
const TAG_SLOW : Int32 = 16

///|
const TAG_REV : Int32 = 17

///|
const TAG_EUCLID : Int32 = 18

///|
const TAG_DEGRADE : Int32 = 19

///|
const TAG_EVERY : Int32 = 20

///|
const TAG_JUX : Int32 = 21

///|
const TAG_INSTRUMENTS : Int32 = 22

///|
const TAG_SLICE : Int32 = 23

///|
const TAG_SCALAR : Int32 = 24

///|
const TAG_CONTROL : Int32 = 25

///|
const TAG_ITER : Int32 = 26

///|
const TAG_PLY : Int32 = 27

///|
/// Admission proves that every intermediate grid and cycle fits.
fn retime(
  position : Position,
  rate_num~ : Int64,
  rate_den~ : Int64,
  offset~ : Int64 = 0L,
  anchor~ : Int64 = 0L,
) -> Unit {
  guard position.try_retime(rate_num~, rate_den~, offset~, anchor~) else {
    abort("score clock proof violated")
  }
}

///|
fn reflect_time(position : Position, anchor~ : Int64) -> Unit {
  guard position.try_reflect(anchor~) else {
    abort("score reflection proof violated")
  }
}

///|
/// A slow operation uses the reciprocal of its written rate. The event
/// query, periodic signals and one-shot signals all read this same ratio.
fn rate_numerator(image : Image, node : Int32) -> Int64 {
  image_score_i64(
    image,
    if image[node] == TAG_SLOW {
      node + 7
    } else {
      node + 5
    },
  )
}

///|
fn rate_denominator(image : Image, node : Int32) -> Int64 {
  image_score_i64(
    image,
    if image[node] == TAG_SLOW {
      node + 5
    } else {
      node + 7
    },
  )
}

///|
/// A mirrored sample belongs to the preceding slot at an exact boundary.
fn slot_index(
  position : Position,
  image : Image,
  node : Int32,
  before : Bool,
) -> Int32 {
  let weighted = image[node] == TAG_WEIGHTED
  let count = if image[node] == TAG_EUCLID {
    image[node + 2]
  } else {
    image[node + 1]
  }
  let ends = node + 4 + image[node + 1]
  let total = (if weighted { image[ends + count - 1] } else { count }).to_int64()
  let phase = position.phase(before)
  let mut lo = 0
  let mut hi = count - 1
  while lo < hi {
    let mid = (lo + hi) / 2
    let end = if weighted { image[ends + mid] } else { mid + 1 }
    let cmp = compare_slot(phase, total, position.den, end.to_int64())
    if cmp < 0 || (before && cmp == 0) {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  lo
}

///|
fn enter_slot(
  position : Position,
  image : Image,
  node : Int32,
  before : Bool,
) -> Int32 {
  let lo = slot_index(position, image, node, before)
  let weighted = image[node] == TAG_WEIGHTED
  let count = if image[node] == TAG_EUCLID {
    image[node + 2]
  } else {
    image[node + 1]
  }
  let ends = node + 4 + image[node + 1]
  let total = (if weighted { image[ends + count - 1] } else { count }).to_int64()
  let start = (if weighted && lo > 0 { image[ends + lo - 1] } else { lo }).to_int64()
  let width = if weighted { image[ends + lo].to_int64() - start } else { 1L }
  let cycle = position.cycle(before)
  retime(position, rate_num=total, rate_den=width, offset=-start, anchor=cycle)
  lo
}
