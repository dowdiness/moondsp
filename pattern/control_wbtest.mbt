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
      let through = (signal : BusSignal, scale : TimeScale) => {
        BusSignal::Mapped(TimeMap::scaled(scale.inverse()), [signal])
      }
      let provider = through(
        through(through(g_seq, big_scale), big_scale),
        extra_scale,
      )
      let result = Ok(provider.eval(@time.Rational(1L, 2L), After)) catch {
        e => Err(e)
      }
      assert_true(result is Err(TimeOverflow))
      let identity_sig = BusSignal::Continuous(t => t.to_double(), None)
      let scaled = through(identity_sig, big_scale)
      assert_eq(scaled.eval(@time.Rational(s1, 1L), After).get(), Some(1.0))
      true
    },
    count=30,
  )
}

///|
test "ControlTrace::change_end clamps negative one-shot endings to zero" {
  let shifted = ControlSignal::once(
    t => t.to_double(),
    duration=@time.Rational::from_int(1),
  ).through(TimeMap::shifted(@time.Rational::from_int(-2)))
  let trace = ControlTrace(shifted.signal)
  assert_eq(trace.change_end(), Some(@time.Rational::zero()))

  let positive = ControlSignal::once(
    t => t.to_double(),
    duration=@time.Rational::from_int(2),
  ).through(TimeMap::shifted(@time.Rational::from_int(1)))
  assert_eq(
    ControlTrace(positive.signal).change_end(),
    Some(@time.Rational::from_int(3)),
  )
}

///|
test "onset_window caps width at min(arc.start - onset, arc.duration)" {
  let zero = @time.Rational::zero()
  let q1 = @time.Rational(1L, 4L)
  let q3 = @time.Rational(3L, 4L)
  let one = @time.Rational::from_int(1)

  // back = 3/4, duration = 1/4 => width must be 1/4, not 3/4.
  assert_eq(onset_window(@time.Span(q3, one), zero), @time.Span(zero, q1))
  // back = 1/4, duration = 3/4 => width must be 1/4, not 3/4.
  assert_eq(onset_window(@time.Span(q1, one), zero), @time.Span(zero, q1))
  // back = 0 => zero-width window at onset.
  assert_eq(onset_window(@time.Span(zero, one), zero), @time.Span(zero, zero))

  // End-to-end: querying [3/4, 1] on a whole-[0, 1] event only probes [0, 1/4]
  // of the provider, returning only the first quarter-cycle value.
  let provider = sequence([
    Pat::pure(10),
    Pat::pure(20),
    Pat::pure(30),
    Pat::pure(40),
  ])
  let merged = Pat::pure(1).merge_values(provider, (_, v) => v)
  let events = merged.query(@time.Span(q3, one))
  assert_eq(events.length(), 1)
  assert_eq(events[0].value, 10)
}
