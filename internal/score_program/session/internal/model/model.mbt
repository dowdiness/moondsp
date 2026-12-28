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
  next_grant,
  setting,
}

///|
pub fn rewind(a : Arena, run : @core.Performance) -> Unit {
  @core.restart(run, @core.selection(a))
}

///|
/// Kept separate from `internal/compiled_score.PoolProfile` so the score
/// compiler package is never linked into the AudioWorklet Wasm binary.
pub struct PoolProfile {
  keys : ReadOnlyArray[@control.Control]
  max_voices : Int32
  /// Whether all its voices ring in one body.
  has_body : Bool
}

///|
pub fn pool_profile(
  keys~ : ReadOnlyArray[@control.Control],
  max_voices~ : Int32,
  has_body~ : Bool,
) -> PoolProfile {
  guard max_voices >= 1 else { abort("pool max_voices must be positive") }
  { keys, max_voices, has_body, }
}

///|
pub fn create(
  clock : @transport.Clock,
  frames : @transport.BlockFrames,
  pools : ReadOnlyArray[PoolProfile],
) -> Session {
  let window = @pattern.QueryWindow::from_span(
    clock.block_span(frames, tempo=try! @transport.Tempo(1000.0)),
  ).unwrap()
  let hz = (clock.ticks_per_cycle() / 240000L).to_int()
  { run: @core.performance(clock, frames), profile: { hz, window, pools, }, }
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
  pools : ReadOnlyArray[PoolProfile]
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
pub fn[T] program(c : BoundScore[T]) -> @core.Program {
  c.program
}

///|
pub fn[T] catalog(c : BoundScore[T]) -> @sound.Catalog {
  c.catalog
}
