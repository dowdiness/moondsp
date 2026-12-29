///|
/// Reads what a score says to its effects, at one moment. An effect can stand on more
/// than one route, as with `.every`, and each of its marks is a way to it: the clock of
/// the mark, and what is set outside it up to the next effect.
///
/// `read_at` takes the moment, `next_part` goes through the parts that play then, and
/// `find_way` finds the way that counts. Then `place_value` and `read_place_controls`
/// read it. No score is kept after the last part.
struct PlaceReader {
  bus : BusReader
  mut program : Program
  /// The moment on the clock of the score, without the repeats before it.
  moment : Position
  /// The moment on the clock of the current part.
  time : Position
  mut entry_tick : Int64
  mut ticks : Int64
  mut part : Int32
}

///|
let no_program : Program = descriptor(no_image)

///|
pub fn place_reader(bus : BusReader) -> PlaceReader {
  {
    bus,
    program: no_program,
    moment: Position(),
    time: Position(),
    entry_tick: 0L,
    ticks: 1L,
    part: 0,
  }
}

///|
/// Read `run` at the moment `ahead` ticks after the present one.
pub fn read_at(reader : PlaceReader, run : Performance, ahead : Int64) -> Unit {
  reader.program = no_program
  reader.part = -1
  guard run.program is Some(program) else { return }
  let ticks = program.ticks
  let tick = run.clock.tick() + ahead
  guard tick <= @clock_grid.last_tick(ticks) else { return }
  let { moment, .. } = reader
  moment.from_tick(tick, ticks)
  let w = program.image
  if w[HEADER_KIND] == KIND_REPEATING_SONG {
    let n = image_score_i64(w, program.table)
    let d = image_score_i64(w, program.table + 2)
    let lap = repetition(tick, ticks, n, d, false)
    if lap != 0L {
      subtract(moment, lap * n, d)
    }
  }
  reader.program = program
}

///|
/// The next part that plays at the moment, or -1. A pattern is one part, 0.
pub fn next_part(reader : PlaceReader) -> Int32 {
  let { program, moment, time, .. } = reader
  let w = program.image
  while reader.part + 1 < program.count {
    reader.part += 1
    if !program.looped {
      let placement = program.placement(reader.part)
      guard at_or_after(
          moment,
          image_score_i64(w, placement + 2),
          image_score_i64(w, placement + 4),
        ) &&
        !at_or_after(
          moment,
          image_score_i64(w, placement + 6),
          image_score_i64(w, placement + 8),
        ) else {
        continue
      }
      time.mixed(moment.c, moment.num, moment.den)
      subtract_origin(time, w, placement, 0L)
      apply_section_rate(time, w, placement, to=SectionTime)
    } else {
      time.mixed(moment.c, moment.num, moment.den)
    }
    reader.entry_tick = 0L
    reader.ticks = program.ticks
    return reader.part
  }
  reader.program = no_program
  -1
}

///|
/// The first of `ways` that plays in this part, or 0. A way is the link of its mark. Only
/// one branch of an `.every` plays at a time, and what was written first comes first.
pub fn find_way(reader : PlaceReader, ways : ReadOnlyArray[Int32]) -> Int32 {
  let { program, bus, time, .. } = reader
  for way in ways {
    bus.time.mixed(time.c, time.num, time.den)
    bus.before = false
    if bus.map_clock(program.image, program.image[way + 2], false) {
      return way
    }
  }
  0
}

///|
/// What `op`, a value in the brackets of the effect, gives on the clock of `way`.
pub fn place_value(
  reader : PlaceReader,
  way : Int32,
  op : Int32,
) -> @control.ControlValue {
  let { program, bus, time, .. } = reader
  eval_control_op(
    bus,
    program.image,
    op,
    program.image[way + 2],
    time.c,
    time.num,
    time.den,
    reader.entry_tick,
    reader.ticks,
  )
}

///|
/// Populate `said` with all sound controls active on `way` up to the next
/// effect place, clearing `said` first.
pub fn read_place_controls(
  reader : PlaceReader,
  way : Int32,
  said : FixedArray[@control.ControlValue],
) -> Unit {
  said.fill(@control.ControlValue::absent())
  let { program, bus, time, .. } = reader
  walk_route(
    bus,
    program.image,
    program.image[way],
    WalkPlace,
    time.c,
    time.num,
    time.den,
    reader.entry_tick,
    reader.ticks,
    -1,
    empty_schema,
    0UL,
    0UL,
    said,
  )
}

///|
/// How many reads all `ways` of an effect with the values `ops` cost at most.
pub fn place_work(
  w : FixedArray[Int32],
  ways : ReadOnlyArray[Int32],
  ops : ReadOnlyArray[Int32],
) -> Int32 {
  let clock_work = clock => {
    for link = clock, work = 1; link != 0; {
      continue w[link], work + 1
    } nobreak {
      work
    }
  }
  let value_work = op => {
    if control_has_provider(w[op + 1]) {
      control_work_cost(w[control_work(op, w[op + 2])])
    } else {
      0
    }
  }
  let mut work = 0
  for way in ways {
    let clock = clock_work(w[way + 2])
    work += clock
    for op in ops {
      work += clock + value_work(op)
    }
    for link = w[way]; link != 0; link = w[link] {
      work += 1
      let op = w[link + 1]
      guard place_of(op) < 0 else { break }
      if @control.Control::is_encoded_about_sound(
          op_key_for_instrument(Local(w), op, -1),
        ) {
        work += clock_work(w[link + 2]) + value_work(op)
      }
    }
  }
  work
}

///|
/// Whether any of `keys` is set on `way`.
pub fn way_sets(
  w : FixedArray[Int32],
  way : Int32,
  keys : ArrayView[@control.Control],
) -> Bool {
  let image = Local(w)
  for link = w[way]; link != 0 && place_of(w[link + 1]) < 0; link = w[link] {
    if keys.any(key => sets_key(image, w[link + 1], key)) {
      return true
    }
  }
  false
}
