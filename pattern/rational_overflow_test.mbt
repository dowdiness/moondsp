///|
fn r(num : Int32, den : Int32) -> @time.Rational {
  @time.Rational(num.to_int64(), den.to_int64())
}

///|
test "TimeMap queries do not wrap or panic near Int64::max_value" {
  let max_val = 9223372036854775807L
  @feat.small_check_error(
    (c : NearMaxSpanCase) => {
      let near_max = @time.Span(
        @time.Rational(max_val - c.backoff, 1L),
        @time.Rational(max_val - c.backoff + c.width, 1L),
      )
      let big_scale = @pattern.TimeScale(@time.Rational(1000000L, 1L))
      let fast_pat = @pattern.Pat::pure(1).fast(big_scale)
      let rev_pat = @pattern.Pat::pure(1).rev()
      let seq_pat = @pattern.sequence([
        @pattern.Pat::pure(1),
        @pattern.Pat::pure(2),
      ])
      assert_eq(rev_pat.query(near_max).length(), c.width.to_int())
      assert_true(
        (Ok(fast_pat.query(near_max)) catch { e => Err(e) })
        is Err(TimeOverflow),
      )
      assert_true(
        (Ok(seq_pat.query(near_max)) catch { e => Err(e) }) is Err(TimeOverflow),
      )
      let rest : @pattern.Pat[Int32] = @pattern.Pat::silence()
      assert_true(rest.query(near_max).is_empty())
    },
    max_size=32,
  )
}

///|
test "an overflowing piece rolls back earlier pieces and layers, preserving the caller's prefix" {
  let c = 4611686018427387902L
  let arc = @time.Span(@time.Rational(c, 1L), @time.Rational(c + 2L, 1L))
  let unit = @time.Span(r(0, 1), r(1, 1))
  let seed = @pattern.Pat::pure(7)
  let out = seed.query(unit)
  // The first doubled cycle ends at Int64.max_value - 1. The next
  // boundary cannot be represented after the first layer already ran.
  let pat = seed + @pattern.Pat::pure(9).fast(times(2)).rev()
  let result = Ok(pat.query_into(arc, out)) catch { e => Err(e) }
  assert_true(result is Err(TimeOverflow))
  assert_eq(out.length(), 1)
  assert_eq(out[0].part, unit)
  assert_eq(out[0].value, 7)
  pat.query_into(unit, out)
  assert_eq(out.map(e => e.value), [7, 7, 9, 9])
}

///|
test "inverse whole overflow invalidates an otherwise representable fragment" {
  let arc = @time.Span(r(0, 1), r(2, 1))
  // The inner query fits [0, 1), and both fragments map back to [0, 2).
  // Only the second event's whole end (twice Int64.max_value) fails.
  let source = @pattern.Pat::pure(1) +
    @pattern.Pat::pure(2).slow(scale(9223372036854775807L, 1L))
  let out = []
  let result = Ok(source.slow(times(2)).query_into(arc, out)) catch {
    e => Err(e)
  }
  assert_true(result is Err(TimeOverflow))
  assert_true(out.is_empty())
}

///|
test "generic queries report the #569 overflow rather than a rest" {
  let begin = 7686688L * 128L
  let arc = @time.Span(
    @time.Rational(begin * 120001L, 11520000000L),
    @time.Rational((begin + 128L) * 120001L, 11520000000L),
  )
  let pat = @pattern.Pat::pure(0).fast(scale(9999997L, 10000000L))
  let result = Ok(pat.query(arc)) catch { e => Err(e) }
  assert_true(result is Err(TimeOverflow))
}

///|
test "a failed subdivision restores scratch and caller buffers" {
  let c = 4611686018427387904L
  let late = @time.Span(@time.Rational(c, 1L), @time.Rational(c + 1L, 1L))
  let pat = @pattern.Pat::pure(3).ply(@pattern.PlyCount(2))
  let out = []
  let result = Ok(pat.query_into(late, out)) catch { e => Err(e) }
  assert_true(result is Err(TimeOverflow))
  assert_true(out.is_empty())
  pat.query_into(@time.Span(r(0, 1), r(1, 1)), out)
  assert_eq(out.map(e => e.part.start), [r(0, 1), r(1, 2)])
}

///|
test "ControlTrace distinguishes an impossible reflection from a valid late slot" {
  let max_val = 9223372036854775807L
  let min_val = -9223372036854775808L
  let epoch = @identity.SourceEpoch::SourceEpoch(1L)
  let source = @identity.SourceAtomId::SourceAtomId(epoch, 1L)
  let ramp = @pattern.ControlSignal::continuous(t => t.to_double())
  let rev_bus = @pattern.ControlBus(
    key=LowpassCutoff,
    signal=ramp.through(@pattern.TimeMap::mirrored()),
    source~,
  )
  let rev_trace = @pattern.ControlBus::traces_for([rev_bus], source)[0]
  let high = Ok(rev_trace.value_at(@time.Rational(max_val, 1L))) catch {
    e => Err(e)
  }
  let low = Ok(rev_trace.value_before(@time.Rational(min_val, 1L))) catch {
    e => Err(e)
  }
  assert_true(high is Err(TimeOverflow))
  assert_true(low is Err(TimeOverflow))
  assert_eq(
    rev_trace.value_before(@time.Rational(max_val, 1L)).get(),
    Some((max_val - 1L).to_double()),
  )

  let seq_bus = @pattern.ControlBus(
    key=LowpassCutoff,
    signal=@pattern.ControlSignal::mapped(@pattern.TimeMap::sequence(2), [
      ramp, ramp,
    ]),
    source~,
  )
  let trace = @pattern.ControlBus::traces_for([seq_bus], source)[0]
  for c in [min_val, max_val] {
    assert_eq(trace.value_at(@time.Rational(c, 1L)).get(), Some(c.to_double()))
  }
}

///|
test "a scaled control stays bound across the #569 window" {
  let source = @pattern.ControlSignal::continuous(_ => 440.0)
  let fast = source.through(
    @pattern.TimeMap::scaled(scale(9999997L, 10000000L)),
  )
  for block in [7686688L, 7686689L, 7686690L] {
    let start = block * 128L
    let t = @time.Rational(start * 120001L, 11520000000L)
    assert_eq(fast.value_at(t).get(), Some(440.0))
  }
}

///|
test "placement and span arithmetic report the same typed time failure" {
  let max = @time.Rational(9223372036854775807L, 1L)
  let min = @time.Rational(-9223372036854775808L, 1L)
  let unit = @time.Span(r(0, 1), r(1, 1))
  let later = @pattern.Placement(origin=max)
  let earlier = @pattern.Placement(origin=min)
  assert_true(
    (Ok(later.to_parent_time(unit)) catch { e => Err(e) }) is Err(TimeOverflow),
  )
  assert_true(
    (Ok(earlier.to_local_time(unit)) catch { e => Err(e) }) is Err(TimeOverflow),
  )
  assert_true(
    (Ok(unit.shift(max)) catch { e => Err(e) }) is Err(@time.Overflow),
  )
  assert_true(
    (Ok(@time.Span(min, max).length()) catch { e => Err(e) })
    is Err(@time.Overflow),
  )
}

///|
#derive(Debug)
priv struct NearMaxSpanCase {
  width : Int64
  backoff : Int64
}

///|
impl @feat.Enumerable for NearMaxSpanCase with fn enumerate() {
  let cases : Array[NearMaxSpanCase] = []
  for w in 1..<=4 {
    for extra in 0..<8 {
      cases.push(NearMaxSpanCase::{
        width: w.to_int64(),
        backoff: (w + extra).to_int64(),
      })
    }
  }
  @feat.finite(@list.List(cases))
}

///|
test "the first moment of all has no side before it, whatever takes turns there" {
  let first = @time.Rational::from_int64(-9223372036854775808L)
  let source = @identity.SourceAtomId(@identity.SourceEpoch(1L), 1L)
  let one = @pattern.ControlSignal::of_value(1.0)
  let two = @pattern.ControlSignal::of_value(2.0)
  let trace = signal => {
    let bus = @pattern.ControlBus(key=LowpassCutoff, signal~, source~)
    @pattern.ControlBus::traces_for([bus], source)[0]
  }
  let every = trace(
    @pattern.ControlSignal::mapped(
      @pattern.TimeMap::every(@time.CycleCount(3)),
      [one, two],
    ),
  )
  let before = Ok(every.value_before(first)) catch { e => Err(e) }
  assert_true(before is Err(TimeOverflow))
  let turns = trace(
    @pattern.ControlSignal::mapped(
      @pattern.TimeMap::turns(
        @pattern.Turns([(one, @time.CycleCount(2)), (two, @time.CycleCount(1))]),
      ),
      [one, two],
    ),
  )
  let at = Ok(turns.value_at(first)) catch { e => Err(e) }
  assert_true(at is Err(TimeOverflow))
}
