///|
struct Session {
  run : @core.Performance
  profile : Profile
}

///|
#cfg(target="wasm-gc")
pub using @core {warmup_region}

///|
pub using @core {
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
  setting,
  stop_tick,
  end_cycle,
}

///|
pub fn rewind(a : Arena, run : @core.Performance) -> Unit {
  @core.restart(run, @core.selection(a))
}

///|
pub fn create(
  clock : @transport.Clock,
  frames : @transport.BlockFrames,
  keys : FixedArray[FixedArray[@control.Control]],
) -> Session {
  let window = @pattern.QueryWindow::from_span(
    clock.block_span(frames, tempo=try! @transport.Tempo(1000.0)),
  ).unwrap()
  let hz = (clock.ticks_per_cycle() / 240000L).to_int()
  {
    run: @core.performance(clock, frames),
    profile: {
      hz,
      window,
      keys: FixedArray::makei(keys.length(), i => keys[i].copy()),
    },
  }
}

///|
pub fn run(s : Session) -> @core.Performance {
  s.run
}

///|
pub fn detach(s : Session) -> Unit {
  @core.detach(s.run)
}

///|
pub fn[T] restart(c : BoundScore[T]) -> Unit {
  @core.restart(c.target.session.run, c.program)
}

///|
pub fn[T] replace(c : BoundScore[T], edit : @core.ScoreMatch) -> Bool {
  @core.matches_candidate(edit, c.program) &&
  @core.replace(c.target.session.run, edit)
}

///|
struct Destination[T] {
  owner : T
  session : Session
}

///|
pub struct Profile {
  hz : Int32
  window : @pattern.QueryWindow
  keys : FixedArray[FixedArray[@control.Control]]
}

///|
pub struct BoundScore[T] {
  priv target : Destination[T]
  program : @core.Program
  catalog : @sound.Catalog
}

///|
pub fn[T] destination(owner : T, session : Session) -> Destination[T] {
  { owner, session, }
}

///|
pub fn[T] profile(target : Destination[T]) -> Profile {
  target.session.profile
}

///|
pub fn[T] bind(
  target : Destination[T],
  program : @core.Program,
  catalog : @sound.Catalog,
) -> BoundScore[T] {
  { target, program, catalog, }
}

///|
pub fn[T] owner(c : BoundScore[T]) -> T {
  c.target.owner
}

///|
pub fn[T] BoundScore::finite_end(self : BoundScore[T]) -> @time.Rational? {
  @core.finite_end(self.program)
}

///|
pub fn[T] BoundScore::is_song(self : BoundScore[T]) -> Bool {
  @core.is_song(self.program)
}

///|
pub fn[T] program(c : BoundScore[T]) -> @core.Program {
  c.program
}

///|
pub fn[T] catalog(c : BoundScore[T]) -> @sound.Catalog {
  c.catalog
}

///|
pub fn[T] song(c : BoundScore[T]) -> Bool {
  c.is_song()
}

///|
pub fn[T] ending(c : BoundScore[T]) -> @time.Rational? {
  c.finite_end()
}
