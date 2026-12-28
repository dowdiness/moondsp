///|
pub const MAX_SAMPLE_RATE : Int32 = 384000

///|
pub struct PoolProfile {
  keys : ReadOnlyArray[@control.Control]
  max_voices : Int32
  /// Whether all its voices ring in one body, so that they cannot go to different places.
  has_body : Bool
}

///|
pub fn PoolProfile::PoolProfile(
  keys~ : ReadOnlyArray[@control.Control],
  max_voices~ : Int32,
  has_body~ : Bool = false,
) -> PoolProfile {
  guard max_voices >= 1 else { abort("pool max_voices must be positive") }
  { keys, max_voices, has_body, }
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
  guard hz > 0 && hz <= MAX_SAMPLE_RATE else {
    abort("invalid playback format")
  }
  { window, hz, pools, }
}

///|
/// An effect that a score writes once after a phrase.
pub(all) struct Place {
  /// Its number among the effects of the catalog.
  effect : Int32
  /// The values in its brackets, each with where it is written.
  values : ReadOnlyArray[(Double, Int32)]
  /// Where it is written.
  at : Int32
  /// The number of the place that it plays into, which is below its own, or -1 for the
  /// mix.
  into : Int32
  /// The section that it stands in.
  section : Int32
}

///|
/// The places of a score, as the routes of its program number them.
pub(all) struct Places {
  written : ReadOnlyArray[Place]
  /// The section that each part plays. A pattern without parts has section 0.
  sections : ReadOnlyArray[Int32]
}

///|
pub let no_places : Places = { written: [], sections: [], }

///|
struct Output {
  program : @read.Program
  catalog : @sound.Catalog
  places : Places
}

///|
pub fn pack(
  program : @read.Program,
  catalog : @sound.Catalog,
  places~ : Places = no_places,
) -> Output {
  { program, catalog, places, }
}

///|
pub fn places(output : Output) -> Places {
  output.places
}

///|
pub fn unpack(output : Output) -> (@read.Program, @sound.Catalog) {
  (output.program, output.catalog)
}
