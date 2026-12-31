///|
/// What a graph calculates of two signals at each sample. Their sum is a mix, which both
/// channels can have.
#derive(Eq, Debug)
pub(all) enum Calculation {
  /// The product.
  Multiply
  /// The first over the second. A divisor nearer to 0 than `LEAST_DIVISOR` counts as that
  /// far from it, on its side, and 0 as above it.
  Divide
  /// The larger one.
  Max
  /// The smaller one.
  Min
}

///|
/// The nearest to 0 that a signal is divided by, so nothing gets more than 1000 times as
/// loud.
pub const LEAST_DIVISOR : Double = 0.001

///|
const LEAST_DIVISOR_F : Float = 0.001

///|
fn divided(a : Float, b : Float) -> Float {
  if b >= LEAST_DIVISOR_F || b <= -LEAST_DIVISOR_F {
    a / b
  } else if b < 0.0 {
    a / -LEAST_DIVISOR_F
  } else {
    a / LEAST_DIVISOR_F
  }
}

///|
pub fn Calculation::of(self : Calculation, a : Float, b : Float) -> Float {
  match self {
    Multiply => a * b
    Divide => divided(a, b)
    Max => if a > b { a } else { b }
    Min => if a < b { a } else { b }
  }
}

///|
/// Compute samples `[from, until)` of `output`.
pub fn Calculation::run(
  self : Calculation,
  a : AudioBuffer,
  b : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  match self {
    Multiply =>
      for i in from..<until {
        output.set(i, a.get(i) * b.get(i))
      }
    Divide =>
      for i in from..<until {
        output.set(i, divided(a.get(i), b.get(i)))
      }
    Max =>
      for i in from..<until {
        let x = a.get(i)
        let y = b.get(i)
        output.set(i, if x > y { x } else { y })
      }
    Min =>
      for i in from..<until {
        let x = a.get(i)
        let y = b.get(i)
        output.set(i, if x < y { x } else { y })
      }
  }
}

///|
/// Where the result is for an `a` and a `b` in these ranges.
pub fn Calculation::range(self : Calculation, a : Range, b : Range) -> Range {
  match self {
    Multiply => a * b
    Divide => a * one_over(b)
    Max => a.max(b)
    Min => a.min(b)
  }
}

///|
/// What the result stays at once `a` and `b` stay at these numbers. `None` is one that nobody
/// knows, or that goes on moving.
pub fn Calculation::rest(self : Calculation, a : Float?, b : Float?) -> Float? {
  match (self, a, b) {
    // Whatever the other does.
    (Multiply | Divide, Some(0.0), _) | (Multiply, _, Some(0.0)) => Some(0.0)
    (_, Some(a), Some(b)) => Some(self.of(a, b))
    _ => None
  }
}

///|
/// Where 1 over a divisor in this range is.
fn one_over(divisor : Range) -> Range {
  let { least, most, } = divisor
  if least >= 0.0 {
    Range(1.0 / most.max(LEAST_DIVISOR), 1.0 / least.max(LEAST_DIVISOR))
  } else if most < 0.0 {
    Range(1.0 / most.min(-LEAST_DIVISOR), 1.0 / least.min(-LEAST_DIVISOR))
  } else {
    Range(-1.0 / LEAST_DIVISOR, 1.0 / LEAST_DIVISOR)
  }
}
