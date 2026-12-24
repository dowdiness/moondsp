///|
/// The longest stretch of musical time a consumer asks a pattern for at once.
/// It always spans a strictly positive duration.
#valtype
pub struct QueryWindow {
  priv span : @time.Rational
}

///|
/// A window spanning `span` cycles, or `None` when `span` is not positive.
pub fn QueryWindow::from_span(span : @time.Rational) -> QueryWindow? {
  if span.numerator() > 0L {
    Some({ span, })
  } else {
    None
  }
}

///|
/// A window of an already validated number of whole cycles.
pub fn QueryWindow::for_cycles(cycles : @time.CycleCount) -> QueryWindow {
  { span: cycles.to_rational(), }
}

///|
pub fn QueryWindow::span(self : QueryWindow) -> @time.Rational {
  self.span
}
