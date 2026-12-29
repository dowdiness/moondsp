///|
struct Session {
  run : @core.Performance
  profile : Profile
}

///|
pub fn create(grid : @meter.TickGrid, frames : @meter.BlockFrames) -> Session {
  let window = @pattern.QueryWindow::from_span(
    grid.block_span(frames, try! @meter.Tempo(1000.0)),
  ).unwrap()
  let hz = (grid.ticks_per_cycle() / 240000L).to_int()
  { run: @core.performance(grid, frames), profile: { hz, window, }, }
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
pub fn[T] replace(
  c : BoundScore[T],
  edit : @core.ScoreMatch,
  now_tick : Int64,
) -> Bool {
  @core.matches_candidate(edit, c.program) &&
  @core.replace(c.target.session.run, edit, now_tick)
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
}

///|
pub struct BoundScore[T] {
  priv target : Destination[T]
  program : @core.Program
  catalog : @palette.Catalog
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
  catalog : @palette.Catalog,
) -> BoundScore[T] {
  { target, program, catalog, }
}

///|
pub fn[T] owner(c : BoundScore[T]) -> T {
  c.target.owner
}

///|
pub fn[T] program(c : BoundScore[T]) -> @core.Program {
  c.program
}

///|
pub fn[T] catalog(c : BoundScore[T]) -> @palette.Catalog {
  c.catalog
}
