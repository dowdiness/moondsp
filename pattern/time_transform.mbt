///|
/// Known musical-time operations. Each operation owns execution and identity;
/// callers cannot attach a misleading identity to an unrelated callback.
pub(all) enum TimeTransform {
  Fast(TimeScale)
  Slow(TimeScale)
  Reverse
}

///|
pub fn[A] TimeTransform::apply(self : TimeTransform, pat : Pat[A]) -> Pat[A] {
  match self {
    Fast(n) => pat.fast(n)
    Slow(n) => pat.slow(n)
    Reverse => pat.rev()
  }
}

///|
fn TimeTransform::signature(self : TimeTransform) -> String {
  match self {
    Fast(n) => "fast:\{n.factor.num}:\{n.factor.den}"
    Slow(n) => "slow:\{n.factor.num}:\{n.factor.den}"
    Reverse => "rev"
  }
}

///|
pub fn[A] TimeTransform::every(
  self : TimeTransform,
  n : @time.CycleCount,
  pat : Pat[A],
) -> Pat[A] {
  every_known(n, p => self.apply(p), pat, self.signature())
}

///|
pub fn[A : WithControls] TimeTransform::jux(
  self : TimeTransform,
  pat : Pat[A],
) -> Pat[A] {
  pat.jux_known(p => self.apply(p), self.signature())
}
