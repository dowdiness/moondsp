///|
fn r(num : Int32, den : Int32) -> @time.Rational {
  @time.Rational(num.to_int64(), den.to_int64())
}

///|
test "TimeMap queries do not wrap or panic near Int64::max_value" {
  let max_val = 9223372036854775807L
  @feat.small_check_error(
    (c : NearMaxSpanCase) => {
      let near_max = @pattern.TimeSpan(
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
  let arc = @pattern.TimeSpan(@time.Rational(c, 1L), @time.Rational(c + 2L, 1L))
  let unit = @pattern.TimeSpan(r(0, 1), r(1, 1))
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
  let arc = @pattern.TimeSpan(r(0, 1), r(2, 1))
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
  let arc = @pattern.TimeSpan(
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
  let late = @pattern.TimeSpan(
    @time.Rational(c, 1L),
    @time.Rational(c + 1L, 1L),
  )
  let pat = @pattern.Pat::pure(3).ply(@pattern.PlyCount(2))
  let out = []
  let result = Ok(pat.query_into(late, out)) catch { e => Err(e) }
  assert_true(result is Err(TimeOverflow))
  assert_true(out.is_empty())
  pat.query_into(@pattern.TimeSpan(r(0, 1), r(1, 1)), out)
  assert_eq(out.map(e => e.part.begin), [r(0, 1), r(1, 2)])
}

///|
test "playback entry placement rolls back earlier mapped events" {
  let pb = @pattern.PatternDoc::control_atom(
      id=pid("placed"),
      key=Note,
      value=60.0,
    )
    .lower()
    .entry(0)
    .unwrap()
  let arc = @pattern.TimeSpan(r(0, 1), r(2, 1))
  let at = @pattern.Placement(origin=@time.Rational(9223372036854775806L, 1L))
  let out = [r(-1, 1)]
  let result = Ok(pb.query_into(arc, at~, item => item.event().part.begin, out)) catch {
    e => Err(e)
  }
  assert_true(result is Err(TimeOverflow))
  assert_eq(out, [r(-1, 1)])
  pb.query_into(
    arc,
    at=@pattern.Placement(),
    item => item.event().part.begin,
    out,
  )
  assert_eq(out, [r(-1, 1), r(0, 1), r(1, 1)])
}

///|
test "ControlTrace distinguishes an impossible reflection from a valid late slot" {
  let max_val = 9223372036854775807L
  let min_val = -9223372036854775808L
  let ramp_id = @identity.PatternNodeId::from_string("ramp")
  let rev_id = @identity.PatternNodeId::from_string("rev")
  let seq_id = @identity.PatternNodeId::from_string("seq")
  let note_id = @identity.PatternNodeId::from_string("note")
  let merge_id = @identity.PatternNodeId::from_string("merge")
  let epoch = @identity.SourceEpoch::SourceEpoch(1L)
  let source = @identity.SourceAtomId::SourceAtomId(epoch, 1L)
  let ramp : @pattern.PatternDoc[@pattern.ControlMap] = @pattern.PatternDoc::continuous(
    id=ramp_id,
    key=LowpassCutoff,
    f=t => t.to_double(),
    signature="t",
    source=Some(source),
  )
  let note_source = @identity.SourceAtomId::SourceAtomId(epoch, 2L)
  let note : @pattern.PatternDoc[@pattern.ControlMap] = @pattern.PatternDoc::atom(
    id=note_id,
    source_atom=note_source,
    value=@pattern.ControlMap::empty(),
  )
  let rev_doc = @pattern.PatternDoc::merge_control(
    id=merge_id,
    left=note,
    right=ramp.rev(id=rev_id),
  )
  let rev_snap = rev_doc.lower_tracked()
  let rev_trace = rev_snap.control_traces(source)[0]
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

  let ramp2_id = @identity.PatternNodeId::from_string("ramp2")
  let ramp2 : @pattern.PatternDoc[@pattern.ControlMap] = @pattern.PatternDoc::continuous(
    id=ramp2_id,
    key=LowpassCutoff,
    f=t => t.to_double(),
    signature="t",
    source=Some(source),
  )
  let seq_doc = @pattern.PatternDoc::merge_control(
    id=merge_id,
    left=note,
    right=@pattern.PatternDoc::sequence(id=seq_id, docs=[ramp, ramp2]),
  )
  let seq_snap = seq_doc.lower_tracked()
  let events = seq_snap
    .entry(0)
    .unwrap()
    .query(
      @pattern.TimeSpan(
        @time.Rational::from_int(0),
        @time.Rational::from_int(1),
      ),
    )
  let trace = events[0].controls().trace(LowpassCutoff).unwrap()
  for c in [min_val, max_val] {
    assert_eq(trace.value_at(@time.Rational(c, 1L)).get(), Some(c.to_double()))
  }
}

///|
test "a scaled control stays bound across the #569 window" {
  let note : @pattern.PatternDoc[@pattern.ControlMap] = @pattern.PatternDoc::atom(
    id=pid("note"),
    value=@pattern.ControlMap::single(Note, 60.0),
  )
  let source : @pattern.PatternDoc[@pattern.ControlMap] = @pattern.PatternDoc::continuous(
    id=pid("control"),
    key=LowpassCutoff,
    f=_ => 440.0,
    signature="constant",
  )
  let fast = source.fast(id=pid("rate"), factor=scale(9999997L, 10000000L))
  let snap = @pattern.PatternDoc::merge_control(
    id=pid("merge"),
    left=note,
    right=fast,
  ).lower()
  for block in [7686688L, 7686689L, 7686690L] {
    let start = block * 128L
    let arc = @pattern.TimeSpan(
      @time.Rational(start * 120001L, 11520000000L),
      @time.Rational((start + 128L) * 120001L, 11520000000L),
    )
    let events = snap.query(arc)
    assert_eq(events.length(), 1)
    assert_eq(events[0].controls().values().get(LowpassCutoff), Some(440.0))
  }
}

///|
test "placement and span arithmetic report the same typed time failure" {
  let max = @time.Rational(9223372036854775807L, 1L)
  let min = @time.Rational(-9223372036854775808L, 1L)
  let unit = @pattern.TimeSpan(r(0, 1), r(1, 1))
  let later = @pattern.Placement(origin=max)
  let earlier = @pattern.Placement(origin=min)
  assert_true(
    (Ok(later.to_parent_time(unit)) catch { e => Err(e) }) is Err(TimeOverflow),
  )
  assert_true(
    (Ok(earlier.to_local_time(unit)) catch { e => Err(e) }) is Err(TimeOverflow),
  )
  assert_true((Ok(unit.shift(max)) catch { e => Err(e) }) is Err(TimeOverflow))
  assert_true(
    (Ok(@pattern.TimeSpan(min, max).duration()) catch { e => Err(e) })
    is Err(TimeOverflow),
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
