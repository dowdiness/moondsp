///|
pub using @model {
  type Session,
  type Destination,
  type BoundScore,
  create,
  destination,
  run,
  owner,
  detach,
  restart,
  replace,
}

///|
pub using @model {program, catalog, song, ending}

///|
#cfg(target="wasm-gc")
pub using @model {warmup_region}

///|
pub using @model {
  type Region,
  type Arena,
  arena,
  arena_base,
  incoming,
  selection,
  select_grant,
  stage_entries,
  continue_selected,
  begin_census,
  mark_reader,
  next_grant,
  rewind,
  setting,
  stop_tick,
  end_cycle,
}
