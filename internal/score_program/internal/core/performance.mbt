///|
struct Performance {
  grid : @meter.TickGrid
  frames : @meter.BlockFrames
  scratch : PartCursor
  query : ScoreQuery
  mut program : Program?
  mut active : FixedArray[Int64]
  mut inactive : FixedArray[Int64]
}

///|
pub fn performance(
  grid : @meter.TickGrid,
  frames : @meter.BlockFrames,
) -> Performance {
  {
    grid,
    frames,
    scratch: cursor(),
    query: query_buffer(),
    program: None,
    active: FixedArray::make(MEMBER_LIMIT, 0L),
    inactive: FixedArray::make(MEMBER_LIMIT, 0L),
  }
}

///|
pub fn detach(run : Performance) -> Unit {
  run.scratch.last = -1L
  run.scratch.view.image = no_image
  clear_query(run.query)
  run.program = None
}

///|
pub fn current(run : Performance) -> Program? {
  run.program
}

///|
pub fn entry_tick(run : Performance, index : Int32) -> Int64 {
  if run.program is Some(p) && p.image[14] == 0 {
    run.active[index]
  } else {
    0L
  }
}

///|
pub fn restart(run : Performance, candidate : Program) -> Unit {
  guard score_i64(candidate.image, candidate.playable_words) ==
    run.grid.ticks_per_cycle() else {
    abort("score compiled for another sample rate")
  }
  if candidate.image[14] == 0 {
    for i in 0..<candidate.image[candidate.table + 1] {
      run.active[i] = 0L
    }
  }
  install(run, candidate)
}

///|
fn install(run : Performance, candidate : Program) -> Unit {
  detach(run)
  run.program = Some(candidate)
}

///|
/// The comparison owns the candidate. A previous decision can invalidate
/// the base, but cannot pair a predecessor table with another candidate.
pub fn replace(
  run : Performance,
  result : ScoreMatch,
  now_tick : Int64,
) -> Bool {
  guard run.program is Some(p) && physical_equal(p, result.base) else {
    return false
  }
  guard run.grid.ticks_per_cycle() ==
    score_i64(result.candidate.image, result.candidate.playable_words) else {
    return false
  }
  match result.comparison {
    DifferentArrangement => return false
    SameSong => ()
    LoopPredecessors(rows) => {
      ignore(inherit_ticks(rows, run.active, run.inactive, now_tick))
      let previous = run.active
      run.active = run.inactive
      run.inactive = previous
    }
  }
  install(run, result.candidate)
  true
}

///|
pub fn notes(run : Performance) -> ScoreQuery {
  run.query
}
