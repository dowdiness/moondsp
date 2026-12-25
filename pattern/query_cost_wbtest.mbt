///|
#derive(Debug)
priv struct BigScale1(Int64)

///|
impl @cqc.Arbitrary for BigScale1 with fn arbitrary(size, rs) {
  @cqc.int_range(0, 1023, inclusive=true)
  .map(d => BigScale1(1073741824L + d.to_int64()))
  .run(size, rs)
}

///|
impl @cqc.Shrink for BigScale1 with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 1073741824L).map(d => BigScale1(1073741824L + d))
}

///|
#derive(Debug)
priv struct ExtraScale2(Int64)

///|
impl @cqc.Arbitrary for ExtraScale2 with fn arbitrary(size, rs) {
  @cqc.int_range(8, 39, inclusive=true)
  .map(n => ExtraScale2(n.to_int64()))
  .run(size, rs)
}

///|
impl @cqc.Shrink for ExtraScale2 with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 8L).map(d => ExtraScale2(8L + d))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct OverflowScaleCase {
  s1 : BigScale1
  s2 : ExtraScale2
}

///|
test "BusSignal::eval guards Int64 overflow and cancels before multiplying" {
  @cqc.check(
    (c : OverflowScaleCase) => {
      let s1 = c.s1.0
      let s2 = c.s2.0
      let g_seq = BusSignal::Mapped(TimeMap::sequence(2), [
        Const(0.5),
        Const(0.5),
      ])
      let big_scale = TimeScale(@time.Rational(s1, 1L))
      let extra_scale = TimeScale(@time.Rational(s2, 1L))
      let provider = g_seq
        .through(TimeTransform::Slow(big_scale).time_map())
        .through(TimeTransform::Slow(big_scale).time_map())
        .through(TimeTransform::Slow(extra_scale).time_map())
      let result = Ok(provider.eval(@time.Rational(1L, 2L), false)) catch {
        e => Err(e)
      }
      assert_true(result is Err(TimeOverflow))
      let identity_sig = BusSignal::Continuous(t => t.to_double(), None)
      let scaled = identity_sig.through(TimeMap::scaled(big_scale.inverse()))
      assert_eq(scaled.eval(@time.Rational(s1, 1L), false).get(), Some(1.0))
      true
    },
    count=30,
  )
}
