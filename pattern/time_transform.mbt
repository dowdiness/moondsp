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

