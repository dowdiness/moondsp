///|
/// Immutable per-instrument dense control layout mapping the 23 built-in
/// controls and one instrument's declared parameters into one flat slot space.
#valtype
struct ParamSchema {
  inner : @core.ParamSchema
}

///|
/// A schema covering only the 23 built-in controls, with no instrument-specific
/// parameters.
pub fn ParamSchema::builtins() -> ParamSchema {
  { inner: @core.ParamSchema::builtins(), }
}

///|
/// Build a dense control layout for one instrument's declared parameters
/// alongside the 23 built-in controls.
pub fn ParamSchema::ParamSchema(
  params : ReadOnlyArray[@control.Control],
) -> ParamSchema {
  { inner: @core.ParamSchema(params), }
}

///|
/// Total number of slots in this schema (built-in controls plus this
/// instrument's declared parameters).
pub fn ParamSchema::slot_count(self : ParamSchema) -> Int32 {
  self.inner.slot_count()
}

///|
/// Resolve `key` to its dense flat slot index (`0 ..< self.slot_count()`), or
/// `-1` if `key` is not part of this schema.
pub fn ParamSchema::slot_of(
  self : ParamSchema,
  key : @control.Control,
) -> Int32 {
  self.inner.slot_of(key)
}

///|
/// A reusable snapshot of control values read from a score at one moment —
/// for a note's onset, a sounding voice's continuous follows, or an effect
/// place. Allocated once per voice, note row, or feed and reused on the audio
/// thread with zero steady-state allocations.
///
/// Indexing with `frame[key]` enforces the active schema and follow mask
/// automatically, so stale values left in the backing buffer from an earlier
/// voice or onset can never be read.
#valtype
struct ControlFrame {
  inner : @core.ControlFrame
}

///|
/// Allocate a reusable control frame with room for at least the 23 built-in
/// controls (or `capacity` total slots when larger).
pub fn ControlFrame::ControlFrame(
  capacity~ : Int32 = @control.Control::all().length(),
) -> ControlFrame {
  { inner: @core.ControlFrame(capacity~), }
}

///|
/// Allocate a reusable control frame sized for `schema`.
pub fn ControlFrame::for_schema(schema : ParamSchema) -> ControlFrame {
  { inner: @core.ControlFrame::for_schema(schema.inner), }
}

///|
/// Allocate a reusable control frame sized for any continuous follow reading.
pub fn ControlFrame::for_follows() -> ControlFrame {
  { inner: @core.ControlFrame::for_follows(), }
}

///|
/// The parameter schema active for the last reading held by this frame.
pub fn ControlFrame::schema(self : ControlFrame) -> ParamSchema {
  { inner: self.inner.schema(), }
}

///|
/// The material time `(c + num/den)` located by the most recent `read_follows`
/// call on this frame.
pub fn ControlFrame::material_time(self : ControlFrame) -> Double {
  self.inner.material_time()
}

///|
/// Read the value of `key` in this frame, or `ControlValue::absent()` if `key`
/// is not part of the active schema or was not included in the active follow
/// reading.
#alias("_[_]")
pub fn ControlFrame::get(
  self : ControlFrame,
  key : @control.Control,
) -> @control.ControlValue {
  self.inner[key]
}

///|
/// Override `key` in this frame (for example, setting `Note`, `SampleNumber`,
/// `Duck`, or envelope adjustments at note dispatch).
#alias("_[_]=_")
pub fn ControlFrame::set(
  self : ControlFrame,
  key : @control.Control,
  value : @control.ControlValue,
) -> Unit {
  self.inner[key] = value
}

///|
/// Populate this frame with all controls active for the onset at `index`,
/// applying row defaults for absent `Pan`, `Begin`, and `End`.
pub fn ControlFrame::read_onset(
  self : ControlFrame,
  bus : BusReader,
  query : ScoreQuery,
  index : Int32,
  schema~ : ParamSchema = ParamSchema::builtins(),
) -> Unit {
  self.inner.read_onset(bus, query, index, schema=schema.inner)
}

///|
/// Clear only the `K` active follow slots (`O(K)` via `ctz` bit-walk), locate
/// `clock` once into this frame's `material_time`, and walk `follower`'s route
/// once (`O(R + K)`). Returns `true` if `follower` has any followed controls.
pub fn ControlFrame::read_follows(
  self : ControlFrame,
  follower : Follower,
  bus : BusReader,
  clock : @transport.Clock,
) -> Bool {
  self.inner.read_follows(follower, bus, clock)
}

///|
/// Populate this frame with all sound controls active on `way` up to the next
/// effect place.
pub fn ControlFrame::read_place(
  self : ControlFrame,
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
  schema~ : ParamSchema = ParamSchema::builtins(),
) -> Unit {
  @core.bind_follower(follower, query, index, keys, schema=schema.inner)
}
