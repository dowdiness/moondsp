///|
/// An upper bound of the seconds from the end of a note, however short, to the end of
/// what this patch makes of it, or `None` if nothing in the patch says that it ends. What
/// goes into `PatchBuilder::input` ends with the note.
///
/// `given` is the least and the most that a score sets a key to, if it does. A key that is
/// set can also be at its default.
#internal(sound_bank)
pub fn[K] Patch::tail(
  self : Patch[K],
  given : (K) -> (Double, Double)?,
) -> Double? {
  @runtime.tail(self.template.graph().raw().optimized_nodes(), (at, param, own) => {
    self.bindings().values(at, param, own, given)
  })
}

///|
/// An upper bound of the seconds after which what went into it makes no difference to what
/// it gives, or `None` if nothing says that it ever ends to make one. `given` is as for
/// `tail`.
#internal(sound_bank)
pub fn[K] Patch::forgets_after(
  self : Patch[K],
  given : (K) -> (Double, Double)?,
) -> Double? {
  @runtime.forgets_after(self.template.graph().raw().optimized_nodes(), (
    at,
    param,
    own,
  ) => self.bindings().values(at, param, own, given))
}

///|
/// Whether it keeps nothing but silence once what went into it, and its shapes, have been
/// over for long. `1 - signal` some time ago, for one, is no silence. `given` is as for `tail`.
#internal(sound_bank)
pub fn[K] Patch::rests_in_silence(
  self : Patch[K],
  given : (K) -> (Double, Double)?,
) -> Bool {
  @runtime.rests_in_silence(self.template.graph().raw().optimized_nodes(), (
    at,
    param,
    own,
  ) => self.bindings().values(at, param, own, given))
}

///|
/// An upper bound of the seconds from the end of a note until this patch is finished, but for
/// a block, so that a voice of it is free and an effect of it sleeps. `None` if nothing in it
/// says that it ever is. This can be long after the `tail`. `given` is as for `tail`.
#internal(sound_bank)
pub fn[K] Patch::finishes_after(
  self : Patch[K],
  given : (K) -> (Double, Double)?,
) -> Double? {
  @runtime.finishes_after(self.template.graph().raw().optimized_nodes(), (
    at,
    param,
    own,
  ) => self.bindings().values(at, param, own, given))
}

///|
/// Whether it has a `PatchBuilder::shape`.
#internal(sound_bank)
pub fn[K] Patch::has_shapes(self : Patch[K]) -> Bool {
  self.template.graph().raw().optimized_nodes().any(node => node is Shape(_))
}

///|
/// What `param` of the live node `at` can be: its `own` value, and the ends of what a
/// score gives.
fn[K] BindingMap::values(
  self : BindingMap[K],
  at : Int32,
  param : NodeParam,
  own : Double,
  given : (K) -> (Double, Double)?,
) -> Array[Double] {
  let values = [own]
  for i, row in self.slots.rows {
    guard row is Some(Numeric(targets)) else { continue }
    for each in targets {
      if each.target.raw.live == at &&
        each.target.param() == param &&
        given(self.slots.keys[i]) is Some((least, most)) {
        values.push(each.unit.convert(least) * each.scale)
        values.push(each.unit.convert(most) * each.scale)
      }
    }
  }
  values
}
