///|
/// A positive factor by which a pattern's time runs faster or slower.
#derive(Eq, Debug)
pub struct TimeScale {
  priv factor : @time.Rational
}

///|
/// `factor` as a scale; `None` unless it is positive.
pub fn TimeScale::new(factor : @time.Rational) -> TimeScale? {
  guard factor.num > 0L else { return None }
  Some({ factor, })
}

///|
/// The scale that leaves time as it is.
pub fn TimeScale::unit() -> TimeScale {
  { factor: @time.Rational::from_int(1), }
}

///|
pub fn TimeScale::factor(self : TimeScale) -> @time.Rational {
  self.factor
}

///|
/// `count` times faster.
pub fn TimeScale::whole(count : CycleCount) -> TimeScale {
  { factor: @time.Rational::from_int(count.count), }
}

///|
/// This scale and then `other`, or `None` if the combined factor overflows `Int64`.
pub fn TimeScale::checked_times(
  self : TimeScale,
  other : TimeScale,
) -> TimeScale? {
  self.factor.checked_mul(other.factor).map(factor => { factor, })
}

///|
/// This scale and then `other`.
pub fn TimeScale::times(self : TimeScale, other : TimeScale) -> TimeScale {
  { factor: self.factor * other.factor, }
}

///|
/// The scale that undoes this one.
pub fn TimeScale::inverse(self : TimeScale) -> TimeScale {
  { factor: @time.Rational(self.factor.den, self.factor.num), }
}

///|
/// A positive number of cycles (`every`).
#derive(Eq, Debug)
pub struct CycleCount {
  priv count : Int32
}

///|
/// `count` cycles; `None` unless it is positive.
pub fn CycleCount::new(count : Int32) -> CycleCount? {
  guard count > 0 else { return None }
  Some({ count, })
}

///|
pub fn CycleCount::count(self : CycleCount) -> Int32 {
  self.count
}

///|
/// A Euclidean rhythm that sounds: `pulses` of `steps` play, spread by
/// Bjorklund's algorithm and rotated left by `rotation`, with
/// 1 ≤ pulses ≤ steps and 0 ≤ rotation < steps.
#derive(Eq, Debug)
pub struct EuclidRhythm {
  priv pulses : Int32
  priv steps : Int32
  priv rotation : Int32
}

///|
/// The rhythm `(pulses, steps, rotation)` writes. More pulses than steps
/// play every step, and any rotation wraps around the steps. `None` when no
/// pulse or no step is written, so nothing would sound.
pub fn EuclidRhythm::new(
  pulses~ : Int32,
  steps~ : Int32,
  rotation~ : Int32 = 0,
) -> EuclidRhythm? {
  guard pulses > 0 && steps > 0 else { return None }
  let r = rotation % steps
  let norm = if r < 0 { r + steps } else { r }
  Some({ pulses: pulses.min(steps), steps, rotation: norm, })
}

///|
pub fn EuclidRhythm::pulses(self : EuclidRhythm) -> Int32 {
  self.pulses
}

///|
pub fn EuclidRhythm::steps(self : EuclidRhythm) -> Int32 {
  self.steps
}

///|
pub fn EuclidRhythm::rotation(self : EuclidRhythm) -> Int32 {
  self.rotation
}

///|
/// Whether each step plays, in order.
fn EuclidRhythm::onsets(self : EuclidRhythm) -> Array[Bool] {
  let spread = bjorklund(self.pulses, self.steps)
  Array::makei(self.steps, i => {
    let idx = if i >= self.steps - self.rotation {
      i - (self.steps - self.rotation)
    } else {
      i + self.rotation
    }
    spread[idx]
  })
}

///|
/// A probability, from 0 to 1.
#derive(Eq, Debug)
pub struct Probability {
  priv value : Double
}

///|
/// `value` as a probability; `None` outside 0 to 1.
pub fn Probability::new(value : Double) -> Probability? {
  guard value >= 0.0 && value <= 1.0 else { return None }
  Some({ value, })
}

///|
pub fn Probability::value(self : Probability) -> Double {
  self.value
}

///|
/// The share of each event's duration that sounds, from 0 to 1. Fractions
/// finer than one billionth are rounded, which keeps later-cycle endpoints
/// representable.
#derive(Eq, Debug)
pub struct GateFraction {
  priv fraction : @time.Rational
}

///|
const MAX_GATE_FRACTION_DENOMINATOR = 1000000000L

///|
/// `fraction` as a gate; `None` outside 0 to 1.
pub fn GateFraction::new(fraction : @time.Rational) -> GateFraction? {
  guard fraction.num >= 0L && fraction.num <= fraction.den else { return None }
  if fraction.den <= MAX_GATE_FRACTION_DENOMINATOR {
    return Some({ fraction, })
  }
  Some({
    fraction: @time.Rational(
      (fraction.to_double() * MAX_GATE_FRACTION_DENOMINATOR.to_double() + 0.5).to_int64(),
      MAX_GATE_FRACTION_DENOMINATOR,
    ),
  })
}

///|
pub fn GateFraction::fraction(self : GateFraction) -> @time.Rational {
  self.fraction
}

///|
/// The largest share one slot of a weighted sequence may take.
pub const SLOT_WEIGHT_LIMIT : Int32 = 16

///|
/// One slot's share of a weighted sequence's cycle, from 1 to
/// `SLOT_WEIGHT_LIMIT`.
#derive(Eq, Debug)
pub struct SlotWeight {
  priv value : Int32
}

///|
/// `value` as a slot weight; `None` outside 1 to `SLOT_WEIGHT_LIMIT`.
pub fn SlotWeight::new(value : Int32) -> SlotWeight? {
  guard value > 0 && value <= SLOT_WEIGHT_LIMIT else { return None }
  Some({ value, })
}

///|
/// The weight of a slot written without one.
pub fn SlotWeight::one() -> SlotWeight {
  { value: 1, }
}

///|
pub fn SlotWeight::value(self : SlotWeight) -> Int32 {
  self.value
}

///|
/// The most a weighted sequence's slot weights may add up to.
pub const WEIGHTED_SLOTS_TOTAL_LIMIT : Int32 = 256

///|
/// The slots of a weighted sequence, each with its share of the cycle: at
/// least one slot, and weights adding up to at most
/// `WEIGHTED_SLOTS_TOTAL_LIMIT`.
pub struct WeightedSlots[A] {
  priv members : Array[A]
  priv weights : Array[Int32]
  priv total : Int32
}

///|
/// One slot.
pub fn[A] WeightedSlots::of(slot : A, weight : SlotWeight) -> WeightedSlots[A] {
  { members: [slot], weights: [weight.value], total: weight.value, }
}

///|
/// These slots and then `slot`; `None` when the weights would add up to
/// more than `WEIGHTED_SLOTS_TOTAL_LIMIT`.
pub fn[A] WeightedSlots::then(
  self : WeightedSlots[A],
  slot : A,
  weight : SlotWeight,
) -> WeightedSlots[A]? {
  let total = self.total + weight.value
  guard total <= WEIGHTED_SLOTS_TOTAL_LIMIT else { return None }
  let members = self.members.copy()
  members.push(slot)
  let weights = self.weights.copy()
  weights.push(weight.value)
  Some({ members, weights, total, })
}

///|
/// `slots` as weighted slots; `None` when there is none or their weights
/// break the bounds above.
pub fn[A] WeightedSlots::new(slots : Array[(A, Int32)]) -> WeightedSlots[A]? {
  guard slots is [(first, first_weight), .. rest] &&
    SlotWeight::new(first_weight) is Some(weight) else {
    return None
  }
  let mut result = WeightedSlots::of(first, weight)
  for slot in rest {
    guard SlotWeight::new(slot.1) is Some(weight) &&
      result.then(slot.0, weight) is Some(next) else {
      return None
    }
    result = next
  }
  Some(result)
}

///|
/// The same weights, each member mapped.
pub fn[A, B] WeightedSlots::map(
  self : WeightedSlots[A],
  f : (A) -> B raise?,
) -> WeightedSlots[B] raise? {
  { members: self.members.map(f), weights: self.weights, total: self.total, }
}

///|
pub fn[A] WeightedSlots::members(self : WeightedSlots[A]) -> Array[A] {
  self.members.copy()
}

///|
pub fn[A] WeightedSlots::weights(self : WeightedSlots[A]) -> Array[Int32] {
  self.weights.copy()
}
