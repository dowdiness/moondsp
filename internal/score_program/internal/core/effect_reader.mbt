///|
/// Reads what a score says to its effects at one moment. An effect can stand on more than
/// one route, as with `.every`, and has a mark on each of them: the step that is there. A
/// mark has a clock, and what is set outside of it up to the next effect.
///
/// `read_at` takes the moment, `next_part` goes through the parts that play then, and
/// `sounding_mark` finds the mark that counts. Then `effect_setting` and
/// `Controls::read_effect` read it. No score is kept after the last part.
///
/// Marks and settings are numbers for who plays the effects, and a `RouteStep` and a
/// `Node` in here.
struct EffectReader {
  reader : ControlReader
  mut program : Program
  /// The moment on the clock of the score, without the laps before it.
  moment : Position
  /// The moment on the clock of the current part.
  time : Position
  mut part : Int32
}

///|
pub fn effect_reader(reader : ControlReader) -> EffectReader {
  {
    reader,
    program: no_program,
    moment: Position(),
    time: Position(),
    part: -1,
  }
}

///|
/// Read `program`, which `run` plays or has played, at `tick`.
/// Nothing plays any more when the run is over.
pub fn read_at(
  reader : EffectReader,
  run : Performance,
  program : Program,
  tick : Int64,
) -> Unit {
  reader.program = no_program
  reader.part = -1
  guard run.program is Some(_) else { return }
  let { image, ticks, .. } = program
  guard tick <= @clock_grid.last_tick(ticks) else { return }
  let { moment, .. } = reader
  moment.from_tick(tick, ticks)
  if image.kind() is RepeatingSong {
    let num = image.song_length_num()
    let den = image.song_length_den()
    subtract_laps(moment, image, lap_at(tick, ticks, num, den, After))
  }
  reader.program = program
}

///|
/// The next part that plays at the moment. A pattern is one part, 0.
pub fn next_part(reader : EffectReader) -> Int32? {
  let { program, moment, time, .. } = reader
  let { image, part_count, is_pattern, .. } = program
  while reader.part + 1 < part_count {
    reader.part += 1
    time.copy_from(moment)
    if !is_pattern {
      let row = image.part(reader.part)
      guard at_or_after(moment, row.start_num(image), row.start_den(image)) &&
        !at_or_after(moment, row.end_num(image), row.end_den(image)) else {
        continue
      }
      row.enter_clock(image, time, 0L)
    }
    return Some(reader.part)
  }
  reader.program = no_program
  None
}

///|
/// The first of `marks` that plays in this part. Only one branch of an `.every` plays at a
/// time, and what was written first comes first.
pub fn sounding_mark(
  reader : EffectReader,
  marks : ReadOnlyArray[Int32],
) -> Int32? {
  let { program: { image, .. }, reader, time, .. } = reader
  for mark in marks {
    reader.time.copy_from(time)
    reader.side = After
    let clock = RouteStep(mark).clock(image)
    if reader.enter_clock(image, clock, is_one_shot=false) {
      return Some(mark)
    }
  }
  None
}

///|
/// What `setting`, a value in the brackets of the effect, gives on the clock of `mark`.
pub fn effect_setting(
  reader : EffectReader,
  mark : Int32,
  setting : Int32,
) -> @control.ControlValue {
  let { program: { image, ticks, .. }, reader, time, .. } = reader
  let clock = RouteStep(mark).clock(image)
  reader.read_control(image, Node(setting), clock, time, 0L, ticks)
}

///|
/// The same for one of `program`.
pub fn effect_reads(
  program : Program,
  marks : ReadOnlyArray[Int32],
  settings : ReadOnlyArray[Int32],
) -> Int32 {
  effect_read_cost(program.image, marks, settings)
}

///|
/// How many reads all `marks` of an effect with `settings` cost at most.
pub fn effect_read_cost(
  image : ScoreImage,
  marks : ReadOnlyArray[Int32],
  settings : ReadOnlyArray[Int32],
) -> Int32 {
  let mut reads = 0
  for mark in marks {
    let mark = RouteStep(mark)
    let clock = 1 + mark.clock(image).length(image)
    reads += clock
    for setting in settings {
      reads += clock + Node(setting).provider_reads(image)
    }
    for step = mark.outward(image); step.exists(); step = step.outward(image) {
      reads += 1
      guard step.effect(image) is None else { break }
      let control = step.control(image)
      if control.key_for(image, -1) is Some(key) &&
        @control.Control::is_encoded_about_sound(key) {
        reads += 1 +
          step.clock(image).length(image) +
          control.provider_reads(image)
      }
    }
  }
  reads
}

///|
/// Whether any of `controls` is set outside of `mark`, before the next effect.
pub fn mark_sets(
  image : ScoreImage,
  mark : RouteStep,
  controls : ArrayView[@control.Control],
) -> Bool {
  for step = mark.outward(image)
      step.exists() && step.effect(image) is None
      step = step.outward(image) {
    let control = step.control(image)
    if controls.any(key => control.sets(image, key)) {
      return true
    }
  }
  false
}
