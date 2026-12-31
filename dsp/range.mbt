///|
/// The numbers between which something stays. An end is infinite where nothing says how
/// far it goes. It is never empty, and neither end is NaN.
#derive(Eq, Debug)
pub struct Range {
  least : Double
  most : Double
}

///|
/// From `least` to `most`. An end that is not a number is infinite.
pub fn Range::Range(least : Double, most : Double) -> Range {
  {
    least: if least.is_nan() {
      @double.neg_infinity
    } else {
      least
    },
    most: if most.is_nan() {
      @double.infinity
    } else {
      most
    },
  }
}

///|
/// Any number at all.
pub fn Range::anything() -> Range {
  Range(@double.neg_infinity, @double.infinity)
}

///|
/// This number and no other.
pub fn Range::only(number : Double) -> Range {
  Range(number, number)
}

///|
/// Where every oscillator and noise stays.
pub fn Range::of_wave() -> Range {
  Range(-1.0, 1.0)
}

///|
/// Where every envelope stays.
pub fn Range::of_envelope() -> Range {
  Range(0.0, 1.0)
}

///|
/// The narrowest range with all of `numbers`, of which there is at least one.
pub fn Range::of(numbers : Array[Double]) -> Range {
  Range(
    numbers.iter().fold(init=numbers[0], (x, y) => x.min(y)),
    numbers.iter().fold(init=numbers[0], (x, y) => x.max(y)),
  )
}

///|
/// How far from 0 it goes at most.
pub fn Range::size(self : Range) -> Double {
  self.least.abs().max(self.most.abs())
}

///|
/// How near it comes to 0.
pub fn Range::nearest(self : Range) -> Double {
  self.least.max(-self.most).max(0.0)
}

///|
/// All sums of a number of each.
pub impl Add for Range with fn add(self, other) {
  Range(self.least + other.least, self.most + other.most)
}

///|
/// All products of a number of each.
pub impl Mul for Range with fn mul(self, other) {
  let product = (a : Double, b : Double) => {
    // An end that is infinite is a number that nobody knows.
    if a == 0.0 || b == 0.0 {
      0.0
    } else {
      a * b
    }
  }
  Range::of([
    product(self.least, other.least),
    product(self.least, other.most),
    product(self.most, other.least),
    product(self.most, other.most),
  ])
}

///|
/// The larger one of a number of each.
pub fn Range::max(self : Range, other : Range) -> Range {
  Range(self.least.max(other.least), self.most.max(other.most))
}

///|
/// The smaller one of a number of each.
pub fn Range::min(self : Range, other : Range) -> Range {
  Range(self.least.min(other.least), self.most.min(other.most))
}
