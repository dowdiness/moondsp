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
/// The place of `key` among the controls of this instrument, if it is one of them.
#alias("_[_]")
pub fn Schema::slot(self : Schema, key : @control.Control) -> Int32? {
  self.inner.slot(key)
}

///|
/// The values of controls at one moment, read from a score for a note that starts, for one
/// that sounds, or for an effect. It is made once and then used again.
///
/// `controls[key]` is absent for what was not read this time, so a value that an earlier
/// note left behind can never be taken for one of this note.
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
/// The cycle on the clock of the section at which `read_follow` last read it.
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
/// All controls that are present, with their values, in the order of their slots.
pub fn Controls::iter2(self : Controls) -> Iter2[@control.Control, Double] {
  self.inner.iter2()
}

///|
pub impl Show for Controls with fn output(self, logger) {
  Show::output(self.inner, logger)
}

///|
/// Read what is set for note `index`, which starts, on the instrument of `schema`. A
/// `.jux` and a `.slice` say what the side and the piece are if the text does not.
pub fn Controls::read_onset(
  self : Controls,
  reader : ControlReader,
  query : ScoreQuery,
  index : Int32,
  schema~ : Schema = builtin_schema,
) -> Unit {
  self.inner.read_onset(reader, query, index, schema=schema.inner)
}

///|
/// Read what `follower` follows at `tick`. False if that is nothing. It costs only what
/// is followed, not what the instrument has.
pub fn Controls::read_follow(
  self : Controls,
  follower : Follower,
  reader : ControlReader,
  tick : Int64,
) -> Bool {
  self.inner.read_follow(follower, reader, tick)
}

///|
/// Read what is set about sound outside of `mark`, up to the next effect.
pub fn Controls::read_effect(
  self : Controls,
  reader : EffectReader,
  mark : Int32,
) -> Unit {
  self.inner.read_effect(reader, mark)
}

///|
/// Follow note `index` of `query` in those of `keys` that change while it sounds.
pub fn follow_note(
  follower : Follower,
  query : ScoreQuery,
  index : Int32,
  keys : ReadOnlyArray[@control.Control],
  schema~ : Schema = builtin_schema,
) -> Unit {
  @core.follow_note(follower, query, index, keys, schema=schema.inner)
}
