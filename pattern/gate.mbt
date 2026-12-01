///|
/// Shorten each discrete event to `fraction` of its authored duration without
/// moving its onset or changing the pattern period. Continuous events are
/// unchanged.
pub fn[A] Pat::gate(self : Pat[A], fraction : GateFraction) -> Pat[A] {
  guard !(self.body is Silence) else { return self }
  let factor = fraction.fraction
  let inner = self
  let children = self.transform_children(pat => pat.gate(fraction))
  make_pat(
    fn(arc) { inner.query(arc).filter_map(event => gate_event(event, factor)) },
    self.metadata.period,
    Opaque(children),
    self.metadata.scope,
    transformed_signature(
      self.entry_signature(),
      "gate:\{factor.num}:\{factor.den}",
    ),
  )
}

///|
fn[A] gate_event(event : Event[A], factor : Rational) -> Event[A]? {
  match event.whole {
    None => Some(event)
    Some(whole) => {
      let gated_whole = TimeSpan(
        whole.begin,
        whole.begin + whole.duration() * factor,
      )
      gated_whole
      .intersect(event.part)
      .map(part => { whole: Some(gated_whole), part, value: event.value, })
    }
  }
}
