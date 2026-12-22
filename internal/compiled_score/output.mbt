///|
pub struct PoolProfile {
  keys : ReadOnlyArray[@control.Control]
  max_voices : Int32
}

///|
pub fn PoolProfile::PoolProfile(
  keys~ : ReadOnlyArray[@control.Control],
  max_voices~ : Int32,
) -> PoolProfile {
  guard max_voices >= 0 else { abort("pool max_voices must be non-negative") }
  { keys, max_voices, }
}

///|
pub struct Request {
  window : @pattern.QueryWindow
  hz : Int32
  pools : ReadOnlyArray[PoolProfile]
}

///|
pub fn Request::Request(
  window~ : @pattern.QueryWindow,
  hz~ : Int32,
  pools~ : ReadOnlyArray[PoolProfile],
) -> Request {
  guard hz > 0 && hz <= 384000 else { abort("invalid playback format") }
  { window, hz, pools, }
}

///|
struct Output {
  program : @read.Program
  catalog : @sound.Catalog
}

///|
pub fn pack(program : @read.Program, catalog : @sound.Catalog) -> Output {
  { program, catalog, }
}

///|
pub fn unpack(output : Output) -> (@read.Program, @sound.Catalog) {
  (output.program, output.catalog)
}
