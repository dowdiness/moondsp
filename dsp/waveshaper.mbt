///|
/// How a `Waveshaper` bends a wave. `Warm` keeps full scale at full scale, and so does `Fold`
/// while the amount is 1 or less, and `Crush` with whole bits.
#derive(Eq, Debug)
pub(all) enum Curve {
  /// Rounds what is loud: `x * sqrt((1 + a²) / (1 + a² x²))`, with the amount `a`.
  Warm
  /// Turns back what is loud, again and again: `sin(π/2 a x)`, over `sin(π/2 a)` while
  /// `a` is below 1.
  Fold
  /// Rounds to the nearest of `2^(bits - 1)` steps between 0 and 1. The amount is the bits,
  /// and need not be whole.
  Crush
}

///|
/// Bends a wave by a `Curve`.
///
/// A curve read only at whole samples makes tones above half the sample rate, which come
/// back below it at wrong pitches. So the wave is taken as a straight line from the last
/// sample to this one, and the curve is averaged along it. For these curves the average
/// has a form in which nothing cancels, however close the two samples are.
///
/// What comes out is therefore half a sample late, and with an amount that bends nothing
/// it is the middle of the two samples, which is 2 dB less at 10 kHz and 48 kHz.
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
/// number, it counts as 0, and above 100 as 100. Bits count as 1 below that, and as 24 above
/// that or if they are not a number. A sample that is not a number counts as 0.
pub fn Waveshaper::tick(
  self : Waveshaper,
  sample : Float,
  amount~ : Float,
) -> Float {
  let from = self.last
  let to = shaped_input(sample)
  self.last = to
  match self.curve {
    Warm => warm_mean(from, to, shaping_amount(amount))
    Fold => fold_mean(from, to, shaping_amount(amount))
    Crush => crush_mean(from, to, steps_of(amount))
  }
}

///|
fn shaped_input(sample : Float) -> Float {
  if sample.is_nan() {
    0.0
  } else {
    clip_sample(sample, LOUDEST_SHAPED)
  }
}

///|
/// The amounts that it takes. One outside counts as the nearest end.
pub fn Curve::amounts(self : Curve) -> Range {
  match self {
    Warm | Fold => Range(0.0, MOST_AMOUNT.to_double())
    Crush => Range(1.0, MOST_BITS.to_double())
  }
}

///|
/// Whether this amount leaves a wave as it is, but for the half sample.
pub fn Curve::bends_nothing(self : Curve, amount : Double) -> Bool {
  let { least, most, } = self.amounts()
  match self {
    Warm | Fold => amount <= least
    Crush => amount >= most
  }
}

///|
/// How much louder something quiet gets with an amount up to this one. Nothing gets louder
/// by more. No two sounds get farther apart by more, but for the steps of `Crush`: they add up to
/// one step to what is between two.
pub fn Curve::most_gain(self : Curve, amount : Double) -> Double {
  let amount = shaping_amount(Float::from_double(amount))
  let gain : Float = match self {
    Warm => warm_gain(amount)
    Fold => fold_gain(amount)
    // Half a step becomes a whole one.
    Crush => 2.0
  }
  gain.to_double()
}

///|
/// Where a signal is once it is bent, for a signal and an amount in these ranges. With `Warm`
/// and `Fold` it gets as loud as full scale, or as the input if that is louder. With `Crush`
/// it is half of the largest step more than the input, whatever the bits are.
pub fn Curve::range(self : Curve, signal : Range, amount~ : Range) -> Range {
  let most = signal.size()
  let limit = match self {
    Warm | Fold => most.max(1.0)
    Crush => most + 0.5
  }
  let level = (most * self.most_gain(amount.most)).min(limit)
  Range(-level, level)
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

///|
const MOST_BITS : Float = 24.0

///|
/// How many steps there are from 0 to 1.
fn steps_of(bits : Float) -> Float {
  // False for what is not a number.
  let bits : Float = if bits < MOST_BITS {
    if bits > 1.0 {
      bits
    } else {
      1.0
    }
  } else {
    MOST_BITS
  }
  fast_exp2_f(bits - 1.0)
}

///|
/// From here on every `Float` is a whole number.
const ALL_WHOLE : Float = 8388608.0

///|
/// The largest `Float` below 1/2 is added and not 1/2, as the largest number below 1/2 plus 1/2 is
/// 1 in `Float`.
fn nearest_whole(value : Float) -> Float {
  if value.abs() >= ALL_WHOLE {
    value
  } else {
    let half : Float = if value < 0.0 { -0.49999997 } else { 0.49999997 }
    Float::from_int(in_range_int(value + half))
  }
}

///|
/// The average of `Crush` on the way from `from` to `to`.
///
/// Let `z` be a value in steps and `r` how far it is from its whole number. That number is
/// the slope of `(z² - r²) / 2`. The difference of the first part, over the way, is the
/// middle of both ends. What is left are squares of numbers up to 1/2, however many steps
/// there are.
fn crush_mean(from : Float, to : Float, steps : Float) -> Float {
  let start = from * steps
  let end = to * steps
  let first = nearest_whole(start)
  let last = nearest_whole(end)
  let mean = if first == last {
    first
  } else {
    let r = start - first
    let s = end - last
    (start + end) * 0.5 - (s - r) * (s + r) * 0.5 / (end - start)
  }
  mean / steps
}
