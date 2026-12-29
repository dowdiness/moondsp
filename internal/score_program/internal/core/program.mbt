///|
pub const SLOT_WORDS : Int32 = 24576

///|
pub const MEMBER_LIMIT : Int32 = 256

///|
pub const SCORE_ROWS = 512

///|
pub const READ_LIMIT : Int32 = 8192

///|
pub fn onset_work(p : Program) -> Int32 {
  p.image[p.prefix + 10]
}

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
let score_controls : ReadOnlyArray[@control.Control] = @control.Control::all()

///|
pub fn member_count(m : Material) -> Int32 {
  m.image[m.root + 1]
}

///|
pub fn occurrence_count(p : Program) -> Int32 {
  p.count
}

///|
pub fn image_words(program : Program) -> Int32 {
  program.size
}

///|
pub fn executable_words(program : Program) -> Int32 {
  program.prefix
}

///|
/// The settings that the score was written with, in the order in which they were written.
pub fn written_setting(program : Program, index : Int32) -> Double {
  image_score_i64(program.image, 2 + 2 * index).reinterpret_as_double()
}

///|
/// The numbers of a program that was made in this instance, from which `seal` makes it again.
pub fn words(program : Program) -> FixedArray[Int32] {
  program.image.writer_words()
}

///|
pub fn follower_maximum(program : Program, pool : Int32) -> Int32 {
  program.image[program.prefix + 13 + pool]
}

///|
pub fn encode_tempo(bpm : Double) -> Int32 raise @transport.TempoOutOfRange {
  @transport.Tempo(bpm).milli_bpm()
}

///|
pub fn tempo(program : Program) -> @transport.Tempo {
  @transport.Tempo::from_valid_milli(program.image[0])
}

///|
pub fn fits_tempo(program : Program, tempo : @transport.Tempo) -> Bool {
  tempo.milli_bpm() <= program.image[1]
}

///|
struct Program {
  image : Image
  mut size : Int32
  mut prefix : Int32
  mut count : Int32
  mut table : Int32
  mut looped : Bool
  mut ticks : Int64
}

///|
struct Material {
  mut image : Image
  mut ticks : Int64
  mut root : Int32
  mut placement : Int32
  mut count : Int32
}

///|
fn blank() -> Material {
  { image: no_image, ticks: 0L, root: 0, placement: 0, count: 0, }
}

///|
fn select(m : Material, p : Program, i : Int32) -> Unit {
  m.image = p.image
  m.ticks = p.ticks
  m.placement = if p.looped { 0 } else { p.placement(i) }
}

///|
/// Where part `i` of a song is written.
fn Program::placement(self : Program, i : Int32) -> Int32 {
  self.table + 5 + self.count + 10 * i
}

///|
fn load_bounds(m : Material, p : Program) -> Unit {
  let w = p.image
  m.root = if p.looped { p.table } else { w[w[m.placement + 1]] }
  m.count = w[m.root + 1]
}

///|
pub fn material(p : Program, i : Int32) -> Material {
  let m = blank()
  select(m, p, i)
  load_bounds(m, p)
  m
}

///|
/// Non-negative ticks exhaust the transport domain. Keep the non-tick
/// cases in the same scalar so the worklet can select without allocation.
pub const OPEN_END : Int64 = -1L

///|
pub const END_OUT_OF_RANGE : Int64 = -2L

///|
pub fn stop_tick(p : Program, clock : @transport.Clock) -> Int64 {
  if p.ticks != clock.ticks_per_cycle() {
    abort("wrong score format")
  }
  if p.image[14] != 1 {
    return OPEN_END
  }
  let tick = clock.endpoint_tick(
    image_score_i64(p.image, p.table),
    image_score_i64(p.image, p.table + 2),
  )
  if tick < 0L {
    END_OUT_OF_RANGE
  } else {
    tick
  }
}

///|
pub fn end_cycle(p : Program) -> Double {
  image_score_i64(p.image, p.table).to_double() /
  image_score_i64(p.image, p.table + 2).to_double()
}
