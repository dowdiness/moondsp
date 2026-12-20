///|
#derive(Eq)
struct Eval {
  value : Double
}

///|
pub impl ArithSym for Eval with fn constant(v) -> Eval {
  { value: v, }
}

///|
pub impl ArithSym for Eval with fn mul(a, b) -> Eval {
  { value: a.value * b.value, }
}

///|
pub impl ArithSym for Eval with fn mix(a, b) -> Eval {
  { value: a.value + b.value, }
}

///|
pub impl ArithSym for Eval with fn clip(a, t) -> Eval {
  let v = a.value
  let clamped = if v > t { t } else if v < -t { -t } else { v }
  { value: clamped, }
}

///|
test "ArithSym Eval: constant" {
  let result : Eval = @moondsp.ArithSym::constant(42.0)
  @debug.assert_eq(result.value, 42.0)
}

///|
test "ArithSym Eval: mul" {
  let a : Eval = @moondsp.ArithSym::constant(3.0)
  let b : Eval = @moondsp.ArithSym::constant(4.0)
  let result = @moondsp.ArithSym::mul(a, b)
  @debug.assert_eq(result.value, 12.0)
}

///|
test "ArithSym Eval: mix" {
  let a : Eval = @moondsp.ArithSym::constant(3.0)
  let b : Eval = @moondsp.ArithSym::constant(4.0)
  let result = @moondsp.ArithSym::mix(a, b)
  @debug.assert_eq(result.value, 7.0)
}

///|
test "ArithSym Eval: clip" {
  let a : Eval = @moondsp.ArithSym::constant(5.0)
  let result = @moondsp.ArithSym::clip(a, 3.0)
  @debug.assert_eq(result.value, 3.0)
}

///|
#derive(Debug)
priv struct ClipThresholdTicks(Int32)

///|
impl @cqc.Arbitrary for ClipThresholdTicks with fn arbitrary(size, rs) {
  ClipThresholdTicks(@cqc.int_range(1, 100, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for ClipThresholdTicks with fn shrink(self) {
  @cqc.Shrink::shrink(self.0)
  .filter(v => v >= 1)
  .map(v => ClipThresholdTicks(v))
}

///|
#derive(Debug)
priv struct ClipExcessTicks(Int32)

///|
impl @cqc.Arbitrary for ClipExcessTicks with fn arbitrary(size, rs) {
  @cqc.frequency([
    (1, @cqc.pure(0)),
    (4, @cqc.int_range(1, 199, inclusive=true)),
  ])
  .map(v => ClipExcessTicks(v))
  .run(size, rs)
}

///|
impl @cqc.Shrink for ClipExcessTicks with fn shrink(self) {
  @cqc.Shrink::shrink(self.0).filter(v => v >= 0).map(v => ClipExcessTicks(v))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct NegativeClipCase {
  threshold_ticks : ClipThresholdTicks
  excess_ticks : ClipExcessTicks
}

///|
test "ArithSym Eval: clip negative" {
  @cqc.check(
    (c : NegativeClipCase) => {
      let threshold = c.threshold_ticks.0.to_double() * 0.25
      let excess = c.excess_ticks.0.to_double() * 0.25
      let a : Eval = @moondsp.ArithSym::constant(-(threshold + excess))
      let result = @moondsp.ArithSym::clip(a, threshold)
      @debug.assert_eq(result.value, -threshold)
      true
    },
    observe=c => [@cqc.classify(c.excess_ticks.0 == 0, "at negative threshold")],
    count=60,
  )
}

///|
impl DspSym for Eval with fn oscillator(self, _waveform) {
  { value: self.value, }
}

///|
impl DspSym for Eval with fn noise(_seed) {
  { value: 0.0, }
}

///|
impl DspSym for Eval with fn adsr(_a, _d, _s, _r) {
  { value: 0.0, }
}

///|
impl DspSym for Eval with fn gain(self, amount) {
  { value: self.value * amount, }
}

///|
impl DspSym for Eval with fn output(self) {
  self
}

///|
impl FilterSym for Eval with fn biquad(self, _mode, _cutoff, _q) {
  self
}

///|
fn[T : FilterSym] exercise_filter() -> T {
  @dsp.ArithSym::constant(1.0)
}

///|
test "FilterSym bound implies ArithSym" {
  let result : Eval = exercise_filter()
  @debug.assert_eq(result.value, 1.0)
}

///|
test "DspSym gain" {
  let input : Eval = @moondsp.ArithSym::constant(10.0)
  let result = @moondsp.DspSym::gain(input, 0.5)
  @debug.assert_eq(result.value, 5.0)
}

///|
test "scale_bipolar maps -1 to from" {
  let input : Eval = @moondsp.ArithSym::constant(-1.0)
  let result = @moondsp.map_bipolar(input, min=200.0, max=400.0)
  @debug.assert_eq(result.value, 200.0)
}

///|
test "scale_bipolar maps 1 to to" {
  let input : Eval = @moondsp.ArithSym::constant(1.0)
  let result = @moondsp.map_bipolar(input, min=200.0, max=400.0)
  @debug.assert_eq(result.value, 400.0)
}

///|
test "scale_bipolar maps 0 to midpoint" {
  let input : Eval = @moondsp.ArithSym::constant(0.0)
  let result = @moondsp.map_bipolar(input, min=200.0, max=400.0)
  @debug.assert_eq(result.value, 300.0)
}

///|
test "scale_unit maps [0, 1] to [from, to]" {
  let zero : Eval = @moondsp.ArithSym::constant(0.0)
  let one : Eval = @moondsp.ArithSym::constant(1.0)
  @debug.assert_eq(@moondsp.map_unit(zero, min=50.0, max=150.0).value, 50.0)
  @debug.assert_eq(@moondsp.map_unit(one, min=50.0, max=150.0).value, 150.0)
}

///|
test "remap maps from_min to to_min" {
  let input : Eval = @moondsp.ArithSym::constant(0.0)
  let result = @moondsp.remap(
    input,
    from_min=0.0,
    from_max=10.0,
    to_min=100.0,
    to_max=200.0,
  )
  @debug.assert_eq(result.value, 100.0)
}

///|
test "remap maps from_max to to_max" {
  let input : Eval = @moondsp.ArithSym::constant(10.0)
  let result = @moondsp.remap(
    input,
    from_min=0.0,
    from_max=10.0,
    to_min=100.0,
    to_max=200.0,
  )
  @debug.assert_eq(result.value, 200.0)
}

///|
test "remap with from_min == from_max returns to_min" {
  let input : Eval = @moondsp.ArithSym::constant(5.0)
  let result = @moondsp.remap(
    input,
    from_min=3.0,
    from_max=3.0,
    to_min=0.0,
    to_max=100.0,
  )
  @debug.assert_eq(result.value, 0.0)
}
