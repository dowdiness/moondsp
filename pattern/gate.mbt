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
    fn(arc, out) {
      let base = out.length()
      inner.query_into(arc, out)
      let mut write = base
      for i in base..<out.length() {
        if gate_event(out[i], factor) is Some(gated) {
          out[write] = gated
          write += 1
        }
      }
      out.truncate(write)
    },
    self.metadata.period,
    Opaque(children),
    self.metadata.scope,
    transformed_signature(
      self.entry_signature(),
      "gate:\{factor.num}:\{factor.den}",
    ),
    repeat_period=self.metadata.repeat_period,
  )
}

///|
fn[A] gate_event(event : Event[A], factor : @time.Rational) -> Event[A]? {
  match event.whole {
    None => Some(event)
    Some(whole) => {
      guard whole.end_
        .checked_sub(whole.begin)
        .bind(dur => dur.checked_mul(factor))
        .bind(scaled => whole.begin.checked_add(scaled))
        is Some(gated_end) else {
        return None
      }
      let gated_whole = TimeSpan(whole.begin, gated_end)
      gated_whole
      .intersect(event.part)
      .map(part => { whole: Some(gated_whole), part, value: event.value, })
    }
  }
}
