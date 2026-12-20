///|
#derive(Debug)
priv enum RatioProbe {
  Zero
  NegZero
  One
  BelowZero(Double)
  AboveOne(Double)
  PosInf
  NegInf
  NaN
  Open(Double)
}

///|
fn RatioProbe::value(self : RatioProbe) -> Double {
  match self {
    Zero => 0.0
    NegZero => -0.0
    One => 1.0
    BelowZero(v) => v
    AboveOne(v) => v
    PosInf => 1.0 / 0.0
    NegInf => -1.0 / 0.0
    NaN => 0.0 / 0.0
    Open(v) => v
  }
}

///|
impl @cqc.Arbitrary for RatioProbe with fn arbitrary(size, rs) {
  let gen_open = @cqc.int_range(1, 1000000, inclusive=false).map(k => {
    RatioProbe::Open(k.to_double() / 1000000.0)
  })
  let gen_below = @cqc.int_range(1, 10000, inclusive=false).map(k => {
    RatioProbe::BelowZero(-(k.to_double() / 1000.0))
  })
  let gen_above = @cqc.int_range(1, 10000, inclusive=false).map(k => {
    RatioProbe::AboveOne(1.0 + k.to_double() / 1000.0)
  })
  @cqc.frequency([
    (4, gen_open),
    (1, @cqc.pure(RatioProbe::Zero)),
    (1, @cqc.pure(RatioProbe::NegZero)),
    (1, @cqc.pure(RatioProbe::One)),
    (2, gen_below),
    (2, gen_above),
    (1, @cqc.pure(RatioProbe::PosInf)),
    (1, @cqc.pure(RatioProbe::NegInf)),
    (1, @cqc.pure(RatioProbe::NaN)),
  ]).run(size, rs)
}

///|
impl @cqc.Shrink for RatioProbe with fn shrink(self) {
  match self {
    Open(v) =>
      @cqc.Shrink::shrink(v)
      .filter(x => x > 0.0 && x < 1.0)
      .map(x => RatioProbe::Open(x))
    BelowZero(v) =>
      @cqc.Shrink::shrink(v)
      .filter(x => x < 0.0)
      .map(x => RatioProbe::BelowZero(x))
    AboveOne(v) =>
      @cqc.Shrink::shrink(v - 1.0)
      .filter(d => d > 0.0)
      .map(d => RatioProbe::AboveOne(1.0 + d))
    _ => Iter::empty()
  }
}

///|
test "OpenUnitRatio::from_double accepts strictly open (0, 1) and rejects boundary or non-finite values" {
  @cqc.check(
    (probe : RatioProbe) => {
      match probe {
        Open(v) => {
          guard @voice_runtime.OpenUnitRatio::from_double(v) is Some(r) else {
            fail("expected Some for open ratio")
          }
          assert_eq(r.value(), v)
        }
        _ =>
          assert_true(
            @voice_runtime.OpenUnitRatio::from_double(probe.value()) is None,
          )
      }
      true
    },
    observe=probe => {
      [
        @cqc.classify(probe is Open(_), "open (0, 1)"),
        @cqc.classify(probe is (Zero | NegZero | One), "boundary 0/1"),
        @cqc.classify(probe is (PosInf | NegInf | NaN), "non-finite"),
        @cqc.classify(probe is (BelowZero(_) | AboveOne(_)), "out of range"),
      ]
    },
    count=120,
  )
}

///|
#derive(Debug)
priv struct GateSpanCase {
  start : Int64
  end_ : Int64
  r1 : Double
  r2 : Double
}

///|
impl @cqc.Arbitrary for GateSpanCase with fn arbitrary(size, rs) {
  let gen_start = @cqc.int_range(0, 999999, inclusive=true).map(x => {
    x.to_int64()
  })
  let gen_ratio = @cqc.int_range(1, 999, inclusive=true).map(k => {
    k.to_double() / 1000.0
  })
  let gen_delta = @cqc.frequency([
    (5, @cqc.int_range(1, 199999, inclusive=true).map(d => d.to_int64())),
    (2, @cqc.pure(0L)),
    (2, @cqc.int_range(1, 49999, inclusive=true).map(d => -d.to_int64())),
  ])
  gen_start
  .zip_with3(gen_delta, gen_ratio.zip(gen_ratio), (start, delta, pair) => {
    let (a, b) = pair
    let (r1, r2) = if a <= b { (a, b) } else { (b, a) }
    GateSpanCase::{ start, end_: start + delta, r1, r2, }
  })
  .run(size, rs)
}

///|
impl @cqc.Shrink for GateSpanCase with fn shrink(self) {
  @cqc.Shrink::shrink((self.start, self.end_ - self.start))
  .filter(t => t.0 >= 0L)
  .map(t => GateSpanCase::{
    start: t.0,
    end_: t.0 + t.1,
    r1: self.r1,
    r2: self.r2,
  })
}

///|
test "scaled_gate_end preserves bounds, monotonicity, proportional scaling, and non-positive guard" {
  @cqc.check(
    (c : GateSpanCase) => {
      let ratio1 = @voice_runtime.OpenUnitRatio::from_double(c.r1).unwrap()
      let ratio2 = @voice_runtime.OpenUnitRatio::from_double(c.r2).unwrap()
      let s1 = @voice_runtime.scaled_gate_end(c.start, c.end_, ratio1)
      let s2 = @voice_runtime.scaled_gate_end(c.start, c.end_, ratio2)
      if c.end_ <= c.start {
        assert_eq(s1, c.start)
        assert_eq(s2, c.start)
      } else {
        // Bounds and monotonicity without duplicating the implementation's rounding formula.
        assert_true(s1 >= c.start && s1 <= c.end_)
        assert_true(s2 >= s1 && s2 <= c.end_)
        let exact1 = (c.end_ - c.start).to_double() * ratio1.value()
        assert_true(((s1 - c.start).to_double() - exact1).abs() <= 0.5)
      }
      true
    },
    observe=c => {
      [
        @cqc.classify(c.end_ > c.start, "positive span"),
        @cqc.classify(c.end_ == c.start, "zero span"),
        @cqc.classify(c.end_ < c.start, "negative span"),
      ]
    },
    count=120,
  )
}
