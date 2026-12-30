///|
/// How a `Waveshaper` bends a wave. Both keep full scale at full scale while the amount is
/// 1 or less, and `Warm` at any amount. What is quiet gets louder.
#derive(Eq, Debug)
pub(all) enum Curve {
  /// Rounds what is loud: `x * sqrt((1 + a²) / (1 + a² x²))`, with the amount `a`.
  Warm
  /// Turns back what is loud, again and again: `sin(π/2 a x)`, over `sin(π/2 a)` while
  /// `a` is below 1.
  Fold
}

///|
/// Bends a wave by a `Curve`.
///
/// A curve read only at whole samples makes tones above half the sample rate, which come
/// back below it at wrong pitches. So the wave is taken as a straight line from the last
/// sample to this one, and the curve is averaged along it. For these curves the average
/// has a form in which nothing cancels, however close the two samples are.
///
/// What comes out is therefore half a sample late, and at an amount of 0 it is the middle
/// of the two samples, which is 2 dB less at 10 kHz and 48 kHz.
struct Waveshaper {
  curve : Curve
  mut last : Float
}

///|
/// More changes nothing that can be heard, and stays far from what a `Float` can hold.
const MOST_AMOUNT : Float = 100.0

///|
/// What is louder counts as this. Its square, times that of the largest amount, still is a
/// `Float`.
const LOUDEST_SHAPED : Float = 1000000.0

///|
pub fn Waveshaper::Waveshaper(curve : Curve) -> Waveshaper {
  { curve, last: 0.0, }
}

///|
pub fn Waveshaper::reset(self : Waveshaper) -> Unit {
  self.last = 0.0
}

///|
/// One sample. The amount can be another one each time. Below 0, or if it is not a
/// number, it counts as 0, and above 100 as 100. A sample that is not a number counts as 0.
pub fn Waveshaper::tick(
  self : Waveshaper,
  sample : Float,
  amount~ : Float,
) -> Float {
  let from = self.last
  let to : Float = if sample.is_nan() {
    0.0
  } else {
    clip_sample(sample, LOUDEST_SHAPED)
  }
  self.last = to
  let amount = shaping_amount(amount)
  match self.curve {
    Warm => warm_mean(from, to, amount)
    Fold => fold_mean(from, to, amount)
  }
}

///|
/// How much louder something quiet gets with an amount up to this one. Nothing gets louder
/// by more, and no two sounds get farther apart by more.
pub fn Curve::most_gain(self : Curve, amount : Double) -> Double {
  let amount = shaping_amount(Float::from_double(amount))
  let gain = match self {
    Warm => warm_gain(amount)
    Fold => fold_gain(amount)
  }
  gain.to_double()
}

///|
/// How loud it can get if the input is at most `most` and the amount at most `amount`: full
/// scale, or as loud as the input if that is louder.
pub fn Curve::most_level(
  self : Curve,
  most : Double,
  amount~ : Double,
) -> Double {
  (most * self.most_gain(amount)).min(most.max(1.0))
}

///|
fn shaping_amount(amount : Float) -> Float {
  // Also false for what is not a number.
  if amount > 0.0 {
    if amount < MOST_AMOUNT {
      amount
    } else {
      MOST_AMOUNT
    }
  } else {
    0.0
  }
}

///|
fn warm_gain(amount : Float) -> Float {
  ((1.0 : Float) + amount * amount).sqrt()
}

///|
/// The average of `Warm` on the way from `from` to `to`.
///
/// The curve is the slope of `sqrt(1 + a² x²)`, up to a factor. The difference of two of
/// them over `to - from` is, multiplied above and below by their sum, a sum over a sum.
fn warm_mean(from : Float, to : Float, amount : Float) -> Float {
  (from + to) *
  warm_gain(amount) /
  (warm_gain(amount * from) + warm_gain(amount * to))
}

///|
const QUARTER_CIRCLE : Float = 1.5707963

///|
fn fold_gain(amount : Float) -> Float {
  if amount < 1.0 {
    (1.0 : Float) / sinc(QUARTER_CIRCLE * amount)
  } else {
    QUARTER_CIRCLE * amount
  }
}

///|
/// The average of `Fold` on the way from `from` to `to`: that of a sine between two
/// phases is the sine in their middle, times `sinc` of half their distance.
fn fold_mean(from : Float, to : Float, amount : Float) -> Float {
  let turned = QUARTER_CIRCLE * amount
  let middle = (from + to) * 0.5
  middle *
  sinc(turned * middle) *
  sinc(turned * (to - from) * 0.5) *
  fold_gain(amount)
}

///|
const TURNS_PER_RADIAN : Float = 0.15915494

///|
/// `sin(x) / x`, and 1 at 0.
fn sinc(x : Float) -> Float {
  if x.abs() < 0.5 {
    let square = x * x
    // The next term is below 2e-8.
    1.0 - square / 6.0 * (1.0 - square / 20.0 * (1.0 - square / 42.0))
  } else {
    // Halves of a turn and more wrap, as a phase does.
    let phase = PhaseStep::from_float_turns(x * TURNS_PER_RADIAN).units
    @trig.sine_of_q32(phase.reinterpret_as_uint()) / x
  }
}
