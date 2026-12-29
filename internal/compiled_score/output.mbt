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
  has_body~ : Bool,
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
/// Which effect it is among all that a text and what becomes of it by edits ever have. A
/// text that is read anew has others.
#derive(Eq)
pub(all) struct PlaceId {
  /// The call that writes it, as long as nobody touches that.
  call : @identity.SourceAtomId
  /// Its number, from 0, among those that the call makes, as a name can be used more often
  /// than once.
  nth : Int32
}

///|
/// An effect that a score writes once after a phrase.
pub(all) struct Place {
  id : PlaceId
  /// Its number among the effects of the catalog.
  effect : Int32
  /// The values in its brackets.
  values : ReadOnlyArray[@sound.EffectValue]
  /// For each of them what reads it in the program, or 0 if it is one number.
  readers : ReadOnlyArray[Int32]
  /// Its marks on the routes of the program, those that count first in front. A place
  /// can be reached in more than one way, as with `.every`.
  ways : ReadOnlyArray[Int32]
  /// Whether `.lpf` is set after it, and whether `.hpf` is.
  has_lowpass : Bool
  has_highpass : Bool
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
struct Output {
  program : @read.Program
  catalog : @sound.Catalog
  places : Places
}

///|
pub fn pack(
  program : @read.Program,
  catalog : @sound.Catalog,
  places : Places,
) -> Output {
  { program, catalog, places, }
}

///|
pub fn unpack(output : Output) -> (@read.Program, @sound.Catalog, Places) {
  (output.program, output.catalog, output.places)
}
