///|
#derive(Eq, Debug)
pub(all) suberror InvalidTimeScale {
  InvalidTimeScale(@time.Rational)
}

///|
/// A positive factor by which a pattern's time runs faster or slower.
#valtype
#derive(Eq, Debug)
pub struct TimeScale {
  priv factor : @time.Rational
}

///|
/// `factor` as a scale; raises `InvalidTimeScale` unless it is positive.
pub fn TimeScale::TimeScale(
  factor : @time.Rational,
) -> TimeScale raise InvalidTimeScale {
  guard factor.num > 0L else { raise InvalidTimeScale(factor) }
  { factor, }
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
pub fn TimeScale::whole(count : @time.CycleCount) -> TimeScale {
  { factor: count.span(), }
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
/// The scale that undoes this one.
pub fn TimeScale::inverse(self : TimeScale) -> TimeScale {
  { factor: @time.Rational(self.factor.den, self.factor.num), }
}

///|
#derive(Eq, Debug)
pub(all) suberror InvalidEuclidRhythm {
  NonPositivePulses(Int32)
  NonPositiveSteps(Int32)
  StepsExceedLimit(Int32)
}

///|
/// A Euclidean rhythm that sounds: `pulses` of `steps` play, spread by
/// Bjorklund's algorithm and rotated left by `rotation`, with
/// 1 ≤ pulses ≤ steps ≤ `@rhythm.MAX_STEPS` and 0 ≤ rotation < steps.
#valtype
#derive(Eq, Debug)
pub struct EuclidRhythm {
  priv pulses : Int32
  priv steps : Int32
  priv rotation : Int32
  priv mask : @rhythm.Rhythm
}

///|
/// The rhythm `(pulses, steps, rotation)` writes. More pulses than steps
/// play every step, and any rotation wraps around the steps. Raises
/// `InvalidEuclidRhythm` when no pulse or no step is written, or when `steps`
/// exceeds `@rhythm.MAX_STEPS`.
pub fn EuclidRhythm::EuclidRhythm(
  pulses~ : Int32,
  steps~ : Int32,
  rotation~ : Int32 = 0,
) -> EuclidRhythm raise InvalidEuclidRhythm {
  guard pulses > 0 else { raise NonPositivePulses(pulses) }
  let mask = @rhythm.Rhythm::euclid(pulses~, steps~, rotation~) catch {
    NonPositiveSteps(n) => raise NonPositiveSteps(n)
    StepsExceedLimit(n) => raise StepsExceedLimit(n)
    NegativePulses(k) => raise NonPositivePulses(k)
    MismatchedLength(_, _) =>
      abort("unreachable: euclid never mismatches length")
  }
  let r = rotation % steps
  let norm = if r < 0 { r + steps } else { r }
  { pulses: mask.pulses(), steps, rotation: norm, mask, }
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
/// The underlying 128-bit rhythmic mask for O(1) hit queries.
pub fn EuclidRhythm::mask(self : EuclidRhythm) -> @rhythm.Rhythm {
  self.mask
}

///|
/// Whether each step plays, in order after rotation. Returns a fresh array.
pub fn EuclidRhythm::onsets(self : EuclidRhythm) -> Array[Bool] {
  self.mask.onsets()
}

///|
#derive(Eq, Debug)
pub(all) suberror InvalidProbability {
  InvalidProbability(Double)
}

///|
/// A probability, from 0 to 1.
#valtype
#derive(Eq, Debug)
pub struct Probability {
  priv value : Double
}

///|
/// `value` as a probability; raises `InvalidProbability` outside 0 to 1.
pub fn Probability::Probability(
  value : Double,
) -> Probability raise InvalidProbability {
  guard value >= 0.0 && value <= 1.0 else { raise InvalidProbability(value) }
  { value, }
}

///|
pub fn Probability::value(self : Probability) -> Double {
  self.value
}

///|
/// The largest repeat count one `ply` transform may apply to each event.
pub const PLY_COUNT_LIMIT : Int32 = 64

///|
/// Why a repeat count cannot construct a `PlyCount`.
#derive(Eq, Debug)
pub(all) suberror PlyCountError {
  NonPositive(Int32)
  ExceedsLimit(Int32)
}

///|
/// How many equal subspans `ply` divides each event into, from 1 to
/// `PLY_COUNT_LIMIT`.
#valtype
#derive(Eq, Debug)
pub struct PlyCount {
  priv value : Int32
}

///|
/// Construct a validated `PlyCount` in `1..=PLY_COUNT_LIMIT`.
pub fn PlyCount::PlyCount(value : Int32) -> PlyCount raise PlyCountError {
  guard value > 0 else { raise NonPositive(value) }
  guard value <= PLY_COUNT_LIMIT else { raise ExceedsLimit(value) }
  { value, }
}

///|
pub fn PlyCount::value(self : PlyCount) -> Int32 {
  self.value
}

///|
/// The largest share one slot of a weighted sequence may take.
pub const SLOT_WEIGHT_LIMIT : Int32 = 16

///|
#derive(Eq, Debug)
pub(all) suberror InvalidSlotWeight {
  InvalidSlotWeight(Int32)
}

///|
/// One slot's share of a weighted sequence's cycle, from 1 to
/// `SLOT_WEIGHT_LIMIT`.
#valtype
#derive(Eq, Debug)
pub struct SlotWeight {
  priv value : Int32
}

///|
/// `value` as a slot weight; raises `InvalidSlotWeight` outside 1 to
/// `SLOT_WEIGHT_LIMIT`.
pub fn SlotWeight::SlotWeight(
  value : Int32,
) -> SlotWeight raise InvalidSlotWeight {
  guard value > 0 && value <= SLOT_WEIGHT_LIMIT else {
    raise InvalidSlotWeight(value)
  }
  { value, }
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
#derive(Eq, Debug)
pub(all) suberror InvalidWeightedSlots {
  EmptySlots
  InvalidWeight(InvalidSlotWeight)
  TotalWeightExceeded(Int32)
}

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
/// These slots and then `slot`; raises `InvalidWeightedSlots` when the weights
/// would add up to more than `WEIGHTED_SLOTS_TOTAL_LIMIT`.
pub fn[A] WeightedSlots::then(
  self : WeightedSlots[A],
  slot : A,
  weight : SlotWeight,
) -> WeightedSlots[A] raise InvalidWeightedSlots {
  let total = self.total + weight.value
  guard total <= WEIGHTED_SLOTS_TOTAL_LIMIT else {
    raise TotalWeightExceeded(total)
  }
  let members = self.members.copy()
  members.push(slot)
  let weights = self.weights.copy()
  weights.push(weight.value)
  { members, weights, total, }
}

///|
/// `slots` as weighted slots; raises `InvalidWeightedSlots` when there is none
/// or their weights break the bounds above.
pub fn[A] WeightedSlots::WeightedSlots(
  slots : Array[(A, Int32)],
) -> WeightedSlots[A] raise InvalidWeightedSlots {
  guard !slots.is_empty() else { raise EmptySlots }
  let members : Array[A] = Array(capacity=slots.length())
  let weights : Array[Int32] = Array(capacity=slots.length())
  let mut total = 0
  for (slot, raw_weight) in slots {
    let weight = SlotWeight(raw_weight) catch {
      err => raise InvalidWeight(err)
    }
    let next_total = total + weight.value
    guard next_total <= WEIGHTED_SLOTS_TOTAL_LIMIT else {
      raise TotalWeightExceeded(next_total)
    }
    members.push(slot)
    weights.push(weight.value)
    total = next_total
  }
  { members, weights, total, }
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
