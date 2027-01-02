///|
/// What plays a program: which one, the notes that it asked for last, and since when each
/// member of a pattern plays.
struct Performance {
  grid : @meter.TickGrid
  frames : @meter.BlockFrames
  cursor : PartCursor
  query : ScoreQuery
  mut program : Program?
  mut entry_ticks : FixedArray[Int64]
  /// For those of the next program, while they are made from the current ones.
  mut next_entry_ticks : FixedArray[Int64]
}

///|
pub fn performance(
  grid : @meter.TickGrid,
  frames : @meter.BlockFrames,
) -> Performance {
  {
    grid,
    frames,
    cursor: PartCursor(),
    query: ScoreQuery(),
    program: None,
    entry_ticks: FixedArray::make(MEMBER_LIMIT, 0L),
    next_entry_ticks: FixedArray::make(MEMBER_LIMIT, 0L),
  }
}

///|
pub fn detach(run : Performance) -> Unit {
  run.cursor.last_lap = -1L
  run.cursor.content.image = no_image
  run.query.clear()
  run.program = None
}

///|
pub fn current(run : Performance) -> Program? {
  run.program
}

///|
pub fn entry_tick(run : Performance, index : Int32) -> Int64 {
  if run.program is Some(program) && program.is_pattern {
    run.entry_ticks[index]
  } else {
    0L
  }
}

///|
pub fn restart(run : Performance, candidate : Program) -> Unit {
  guard candidate.ticks == run.grid.ticks_per_cycle() else {
    abort("score compiled for another sample rate")
  }
  if candidate.is_pattern {
    let { image, .. } = candidate
    for i in 0..<PatternTable(image.body()).member_count(image) {
      run.entry_ticks[i] = 0L
    }
  }
  install(run, candidate)
}

///|
fn install(run : Performance, candidate : Program) -> Unit {
  detach(run)
  // Nothing, if it was made before.
  make_room(run, candidate)
  run.program = Some(candidate)
}

///|
/// Make room for reading `candidate`, which allocates if it is larger than each before it.
pub fn make_room(run : Performance, candidate : Program) -> Unit {
  let { image, playable_words, .. } = candidate
  let measured = MeasuredRow(playable_words)
  run.query.fit(notes=measured.notes_made(image), depth=measured.depth(image))
}

///|
/// The comparison owns the candidate. A previous decision can invalidate
/// the base, but cannot pair a predecessor table with another candidate.
pub fn replace(
  run : Performance,
  result : ScoreMatch,
  now_tick : Int64,
) -> Bool {
  guard run.program is Some(program) && physical_equal(program, result.base) else {
    return false
  }
  guard run.grid.ticks_per_cycle() == result.candidate.ticks else {
    return false
  }
  match result.comparison {
    DifferentArrangement => return false
    SameSong => ()
    LoopPredecessors(predecessors) => {
      let { entry_ticks, next_entry_ticks, .. } = run
      ignore(
        inherit_ticks(predecessors, entry_ticks, next_entry_ticks, now_tick),
      )
      run.entry_ticks = next_entry_ticks
      run.next_entry_ticks = entry_ticks
    }
  }
  install(run, result.candidate)
  true
}

///|
pub fn notes(run : Performance) -> ScoreQuery {
  run.query
}
