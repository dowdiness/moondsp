///|
/// For period n/d, floor(t / period) = floor(floor(t*d) / n).
/// Only the fractional tick remainder is multiplied by d.
fn lap_at(
  tick : Int64,
  grid : Int64,
  n : Int64,
  d : Int64,
  side : BoundarySide,
) -> Int64 {
  let phase = tick % grid * d
  let units = tick / grid * d + phase / grid
  let ends_here = side is Before && phase % grid == 0L
  (units - (if ends_here { 1L } else { 0L })) / n
}

///|
fn subtract_laps(position : Position, image : ScoreImage, lap : Int64) -> Unit {
  if lap != 0L {
    subtract(position, lap * image.song_length_num(), image.song_length_den())
  }
}

///|
/// Goes through the members of the parts that play in one block: the laps of a song in the
/// order of time, then its parts as they are written, then their members.
priv struct PartCursor {
  content : PartContent
  /// The block on the clock of the current part.
  window : Window
  mut from_tick : Int64
  mut until_tick : Int64
  mut lap : Int64
  mut last_lap : Int64
  mut part : Int32
  mut member_index : Int32
}

///|
fn PartCursor::PartCursor() -> PartCursor {
  {
    content: PartContent(),
    window: Window(),
    from_tick: 0L,
    until_tick: 0L,
    lap: 0L,
    last_lap: -1L,
    part: 0,
    member_index: 0,
  }
}

///|
/// The admitted block length is a ceiling. A short output buffer must
/// query only its own interval so onsets stay with the block that plays them.
pub fn begin_block(
  run : Performance,
  tick : Int64,
  tempo : @meter.Tempo,
  up_to~ : @meter.BlockFrames = run.frames,
) -> @meter.ClockStatus {
  let cursor = run.cursor
  cursor.last_lap = -1L
  cursor.content.image = no_image
  run.query.clear()
  guard run.program is Some(program) else { return Completed }
  let width = run.grid
    .block_ticks(run.frames, tempo)
    .min(run.grid.block_ticks(up_to, tempo))
  guard width <= run.grid.last_tick() - tick else { return Exhausted }
  cursor.from_tick = tick
  cursor.until_tick = tick + width
  cursor.part = 0
  cursor.member_index = 0
  let { image, .. } = program
  if image.kind() is RepeatingSong {
    let grid = run.grid.ticks_per_cycle()
    let n = image.song_length_num()
    let d = image.song_length_den()
    cursor.lap = lap_at(cursor.from_tick, grid, n, d, After)
    cursor.last_lap = lap_at(cursor.until_tick, grid, n, d, Before)
  } else {
    cursor.lap = 0L
    cursor.last_lap = 0L
  }
  Completed
}

///|
/// Bring the block onto the clock of the current part. False if the part does not play
/// in it.
fn PartCursor::enter_part(self : PartCursor) -> Bool {
  let { image, ticks, row, .. } = self.content
  let { from, until, .. } = self.window
  from.from_tick(self.from_tick, ticks)
  until.from_tick(self.until_tick, ticks)
  guard row is Some(row) else { return true }
  subtract_laps(from, image, self.lap)
  subtract_laps(until, image, self.lap)
  let end_num = row.end_num(image)
  let end_den = row.end_den(image)
  if at_or_after(from, end_num, end_den) {
    return false
  }
  if at_or_after(until, end_num, end_den) {
    until.set_fraction(end_num, end_den)
  }
  subtract(until, row.start_num(image), row.start_den(image))
  if until.cycle < 0L || (until.cycle == 0L && until.num == 0L) {
    return false
  }
  subtract(from, row.start_num(image), row.start_den(image))
  if from.cycle < 0L {
    from.set_cycle(0L, 0L, 1L)
  }
  let section = row.section(image)
  section.enter_clock(image, from)
  section.enter_clock(image, until)
  true
}

///|
/// The cycle of its section, from 0, that a part of a song is in at `tick`, or `None` while
/// the part does not play. At its end it does not play any more.
pub fn part_cycle(program : Program, part : Int32, tick : Int64) -> Int64? {
  let { image, ticks, .. } = program
  guard is_song(program) else { return None }
  let row = image.part(part)
  let at = Position()
  at.from_tick(tick, ticks)
  let lap = if image.kind() is RepeatingSong {
    lap_at(tick, ticks, image.song_length_num(), image.song_length_den(), After)
  } else {
    0L
  }
  subtract_laps(at, image, lap)
  guard at_or_after(at, row.start_num(image), row.start_den(image)) &&
    !at_or_after(at, row.end_num(image), row.end_den(image)) else {
    return None
  }
  row.enter_clock(image, at, 0L)
  Some(at.cycle)
}

///|
/// Go from the clock of a song, `lap` laps after its start, to that of the section.
fn PartRow::enter_clock(
  self : PartRow,
  image : ScoreImage,
  position : Position,
  lap : Int64,
) -> Unit {
  subtract_laps(position, image, lap)
  subtract(position, self.start_num(image), self.start_den(image))
  self.section(image).enter_clock(image, position)
}

///|
/// Go from the clock of a song, at the start of a part, to that of its section.
fn SectionRow::enter_clock(
  self : SectionRow,
  image : ScoreImage,
  position : Position,
) -> Unit {
  change_rate(
    position,
    rate_num=self.rate_num(image),
    rate_den=self.rate_den(image),
  )
}

///|
/// And back.
fn SectionRow::leave_clock(
  self : SectionRow,
  image : ScoreImage,
  position : Position,
) -> Unit {
  change_rate(
    position,
    rate_num=self.rate_den(image),
    rate_den=self.rate_num(image),
  )
}

///|
pub fn next_member(run : Performance) -> Bool {
  let { cursor, query, .. } = run
  guard run.program is Some(program) else { return false }
  let { content, window, .. } = cursor
  while cursor.lap <= cursor.last_lap {
    while cursor.part < program.part_count {
      if cursor.member_index == 0 {
        content.select(program, cursor.part)
        if !cursor.enter_part() {
          cursor.part += 1
          continue
        }
        content.load_pattern()
      }
      if cursor.member_index < content.member_count {
        find_member_notes(
          query,
          content,
          cursor.member_index,
          window.from,
          window.until,
          entry_tick(run, cursor.member_index),
        )
        query.part = if content.row is Some(_) {
          Some(cursor.part)
        } else {
          None
        }
        query.lap = cursor.lap
        query.locate_start()
        cursor.member_index += 1
        return true
      }
      cursor.member_index = 0
      cursor.part += 1
    }
    cursor.lap += 1L
    cursor.part = 0
  }
  content.image = no_image
  query.clear()
  false
}
