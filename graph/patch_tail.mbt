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
/// Whether something in it moves by itself, with or without notes, so that what it gives
/// depends on how long it has played.
#internal(sound_bank)
pub fn[K] Patch::moves(self : Patch[K]) -> Bool {
  self.template
  .graph()
  .raw()
  .optimized_nodes()
  .any(node => node is (Oscillator(_) | Noise(_) | Vibrato(_)))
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
