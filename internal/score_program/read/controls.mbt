///|
/// Immutable per-instrument dense control layout mapping the 23 built-in
/// controls and one instrument's declared parameters into one flat slot space.
#valtype
struct Schema {
  inner : @core.Schema
}

///|
let builtin_schema : Schema = { inner: @core.Schema::builtins(), }

///|
pub impl Default for Schema with fn default() -> Schema {
  builtin_schema
}

///|
/// Build a dense control layout for one instrument's declared parameters
/// alongside the 23 built-in controls.
pub fn Schema::Schema(params : ReadOnlyArray[@control.Control]) -> Schema {
  { inner: @core.Schema(params), }
}

///|
/// Total number of slots in this schema.
pub fn Schema::length(self : Schema) -> Int32 {
  self.inner.length()
}

///|
/// Resolve `key` to its dense slot index (`0 ..< self.length()`), or `-1` if
/// absent from this schema.
#alias("_[_]")
pub fn Schema::slot(self : Schema, key : @control.Control) -> Int32 {
  self.inner.slot(key)
}

///|
/// A reusable snapshot of control values read from a score at one moment —
/// for a note's onset, a sounding voice's continuous follows, or an effect
/// place. Allocated once and reused on the audio thread with zero allocations.
///
/// Indexing with `controls[key]` enforces the active schema and follow mask
/// automatically, so stale values left from an earlier voice can never be read.
#valtype
struct Controls {
  inner : @core.Controls
}

///|
/// Allocate a reusable control snapshot. Defaults to enough slots for all
/// continuously followed controls; pass `slots` to size for a specific schema.
pub fn Controls::Controls(slots? : Int32) -> Controls {
  { inner: @core.Controls(slots?), }
}

///|
pub impl Default for Controls with fn default() -> Controls {
  Controls()
}

///|
pub fn Controls::schema(self : Controls) -> Schema {
  { inner: self.inner.schema(), }
}

///|
/// The material time `(c + num/den)` located by the most recent `read_follow`.
pub fn Controls::time(self : Controls) -> Double {
  self.inner.time()
}

///|
#alias("_[_]")
pub fn Controls::get(
  self : Controls,
  key : @control.Control,
) -> @control.ControlValue {
  self.inner[key]
}

///|
/// Override `key` in this snapshot with `value` (passing `NaN` clears it).
#alias("_[_]=_")
pub fn Controls::set(
  self : Controls,
  key : @control.Control,
  value : Double,
) -> Unit {
  self.inner[key] = value
}

///|
/// Iterate over all present `(control, value)` pairs in slot order, respecting
/// the active schema and follow mask.
pub fn Controls::iter2(self : Controls) -> Iter2[@control.Control, Double] {
  self.inner.iter2()
}

///|
pub impl Show for Controls with fn output(self, logger) {
  Show::output(self.inner, logger)
}

///|
/// Populate `self` with all controls active for the onset at `index`, applying
/// row defaults for absent `Pan`, `Begin`, and `End`.
pub fn Controls::read_onset(
  self : Controls,
  bus : BusReader,
  query : ScoreQuery,
  index : Int32,
  schema~ : Schema = builtin_schema,
) -> Unit {
  self.inner.read_onset(bus, query, index, schema=schema.inner)
}

///|
/// Clear only the `K` active follow slots (`O(K)` via `ctz`), locate `clock`
/// once into `self.time()`, and walk `follower`'s route once (`O(R + K)`).
/// Returns `true` if `follower` has any followed controls.
pub fn Controls::read_follow(
  self : Controls,
  follower : Follower,
  bus : BusReader,
  clock : @transport.Clock,
) -> Bool {
  self.inner.read_follow(follower, bus, clock)
}

///|
/// Populate `self` with all sound controls active on `way` up to the next
/// effect place.
pub fn Controls::read_place(
  self : Controls,
  reader : PlaceReader,
  way : Int32,
) -> Unit {
  self.inner.read_place(reader, way)
}

///|
/// Bind `follower` to the onset at `index` in `query` for the subset of `keys`
/// that vary dynamically along its route.
pub fn bind_follower(
  follower : Follower,
  query : ScoreQuery,
  index : Int32,
  keys : ReadOnlyArray[@control.Control],
  schema~ : Schema = builtin_schema,
) -> Unit {
  @core.bind_follower(follower, query, index, keys, schema=schema.inner)
}
