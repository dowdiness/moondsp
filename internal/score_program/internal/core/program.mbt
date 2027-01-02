///|
/// How long a program may be, with all that only compares.
pub const PROGRAM_WORDS : Int32 = 196608

///|
pub const MEMBER_LIMIT : Int32 = 2048

///|
pub const NOTE_LIMIT : Int32 = 4096

///|
pub const READ_LIMIT : Int32 = 65536

///|
/// A compiled score that can be played.
struct Program {
  image : ScoreImage
  playable_words : Int32
  /// A pattern is one part.
  part_count : Int32
  is_pattern : Bool
  ticks : Int64
}

///|
let no_image : ScoreImage = ScoreImage([])

///|
let no_program : Program = {
  image: no_image,
  playable_words: 0,
  part_count: 0,
  is_pattern: false,
  ticks: 0L,
}

///|
/// `words` as a program. The first `playable_words` are what plays, and the rest only
/// compares.
pub fn seal(words : FixedArray[Int32], playable_words : Int32) -> Program {
  let image = ScoreImage(words)
  let is_pattern = image.kind() is Pattern
  {
    image,
    playable_words,
    part_count: if is_pattern {
      1
    } else {
      image.part_count()
    },
    is_pattern,
    ticks: MeasuredRow(playable_words).ticks(image),
  }
}

///|
/// The fastest tempo, in thousandths of a beat per minute, at which a song of `n / d` cycles
/// is no shorter than a block, which has `width / grid` cycles at 1000 beats per minute.
pub fn highest_tempo_for(
  n : Int64,
  d : Int64,
  width : Int64,
  grid : Int64,
) -> Int32 {
  // The reduced factors of a block are at most 65536 * 1_000_000 and 384000 * 240000.
  let scale = grid * 1000000L
  let high = @clock_grid.wide_high(n, scale)
  let low = (n * scale).reinterpret_as_uint64()
  let mut lo = 0
  let mut hi = @meter.MAX_MILLI_BPM + 1
  while hi - lo > 1 {
    let mid = (lo + hi) / 2
    let span = width * mid.to_int64()
    let other = @clock_grid.wide_high(d, span)
    if high > other ||
      (high == other && low >= (d * span).reinterpret_as_uint64()) {
      lo = mid
    } else {
      hi = mid
    }
  }
  lo
}

///|
/// The numbers from which `seal` makes `program` again.
pub fn words(program : Program) -> FixedArray[Int32] {
  program.image.0
}

///|
pub fn word_count(program : Program) -> Int32 {
  program.image.0.length()
}

///|
pub fn playable_words(program : Program) -> Int32 {
  program.playable_words
}

///|
/// How deep what it plays is at most.
pub fn depth(program : Program) -> Int32 {
  MeasuredRow(program.playable_words).depth(program.image)
}

///|
/// The most notes that one block can meet.
pub fn most_notes(program : Program) -> Int32 {
  MeasuredRow(program.playable_words).notes(program.image)
}

///|
/// The most reads that the notes of one block can cost.
pub fn onset_reads(program : Program) -> Int32 {
  MeasuredRow(program.playable_words).onset_reads(program.image)
}

///|
/// The most reads that following one note of `pool` can cost in one block.
pub fn most_follower_reads(program : Program, pool : Int32) -> Int32 {
  MeasuredRow(program.playable_words).follower_reads(program.image, pool)
}

///|
/// The settings that the score was written with, in the order in which they were written.
pub fn written_setting(program : Program, index : Int32) -> Double {
  program.image.written_setting(index)
}

///|
pub fn encode_tempo(bpm : Double) -> Int32 raise @meter.TempoOutOfRange {
  @meter.Tempo(bpm).milli_bpm()
}

///|
pub fn tempo(program : Program) -> @meter.Tempo {
  @meter.Tempo::from_valid_milli(program.image.milli_bpm())
}

///|
pub fn fits_tempo(program : Program, tempo : @meter.Tempo) -> Bool {
  let measured = MeasuredRow(program.playable_words)
  tempo.milli_bpm() <= measured.highest_milli_bpm(program.image)
}

///|
pub fn part_count(program : Program) -> Int32 {
  program.part_count
}

///|
/// The ID of a part of a song.
pub fn part_id(program : Program, part : Int32) -> String {
  let { image, .. } = program
  image.name_text(image.part(part).name(image))
}

///|
pub fn is_song(program : Program) -> Bool {
  !program.is_pattern
}

///|
/// How long a song is until it ends or repeats. A pattern has none.
pub fn song_duration(program : Program) -> @time.Rational? {
  if program.is_pattern {
    None
  } else {
    let { image, .. } = program
    Some(@time.Rational(image.song_length_num(), image.song_length_den()))
  }
}

///|
pub fn finite_end(program : Program) -> @time.Rational? {
  guard program.image.kind() is Song else { return None }
  song_duration(program)
}

///|
pub fn end_cycle(program : Program) -> Double {
  let { image, .. } = program
  image.song_length_num().to_double() / image.song_length_den().to_double()
}

///|
/// Non-negative ticks exhaust the transport domain. Keep the non-tick
/// cases in the same scalar so that a player can select without allocation.
pub const OPEN_END : Int64 = -1L

///|
pub const END_OUT_OF_RANGE : Int64 = -2L

///|
pub fn stop_tick(program : Program, grid : @meter.TickGrid) -> Int64 {
  if program.ticks != grid.ticks_per_cycle() {
    abort("wrong score format")
  }
  let { image, .. } = program
  guard image.kind() is Song else { return OPEN_END }
  let tick = grid.endpoint_tick(
    image.song_length_num(),
    image.song_length_den(),
  )
  if tick < 0L {
    END_OUT_OF_RANGE
  } else {
    tick
  }
}

///|
/// What one part of a score plays, loaded into an object that is used again.
struct PartContent {
  mut image : ScoreImage
  mut ticks : Int64
  /// Where the song has it. A pattern is not in a song.
  mut row : PartRow?
  mut pattern : PatternTable
  mut member_count : Int32
}

///|
fn PartContent::PartContent() -> PartContent {
  {
    image: no_image,
    ticks: 0L,
    row: None,
    pattern: PatternTable(0),
    member_count: 0,
  }
}

///|
/// Where it is. `load_pattern` reads what it plays, if it plays in a block at all.
fn PartContent::select(
  self : PartContent,
  program : Program,
  part : Int32,
) -> Unit {
  let { image, ticks, is_pattern, .. } = program
  self.image = image
  self.ticks = ticks
  self.row = if is_pattern { None } else { Some(image.part(part)) }
}

///|
fn PartContent::load_pattern(self : PartContent) -> Unit {
  let { image, row, .. } = self
  self.pattern = match row {
    None => PatternTable(image.body())
    Some(row) => row.section(image).pattern(image)
  }
  self.member_count = self.pattern.member_count(image)
}

///|
pub fn part_content(program : Program, part : Int32) -> PartContent {
  let content = PartContent()
  content.select(program, part)
  content.load_pattern()
  content
}

///|
pub fn member_count(content : PartContent) -> Int32 {
  content.member_count
}
