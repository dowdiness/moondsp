///|
fn r(num : Int32, den : Int32) -> @time.Rational {
  @time.Rational(num.to_int64(), den.to_int64())
}

///|
test "TimeMap and gate queries do not wrap or panic near Int64::max_value" {
  let max_val = 9223372036854775807L
  let near_max = @pattern.TimeSpan(
    @time.Rational(max_val - 2L, 1L),
    @time.Rational(max_val, 1L),
  )
  let big_scale = @pattern.TimeScale::new(@time.Rational(1000000L, 1L)).unwrap()
  let fast_pat = @pattern.Pat::pure(1).fast(big_scale)
  assert_eq(fast_pat.query(near_max).length(), 0)

  let rev_pat = @pattern.Pat::pure(1).rev()
  assert_eq(rev_pat.query(near_max).length(), 0)

  let seq_pat = @pattern.sequence([@pattern.Pat::pure(1), @pattern.Pat::pure(2)])
  assert_eq(seq_pat.query(near_max).length(), 0)

  let gated = @pattern.Pat::pure(1).gate(
    @pattern.GateFraction::new(r(1, 3)).unwrap(),
  )
  let at_max = @pattern.TimeSpan(
    @time.Rational(max_val - 1L, 1L),
    @time.Rational(max_val, 1L),
  )
  assert_eq(gated.query(at_max).length(), 0)
}

///|
test "ControlTrace evaluation returns absent instead of wrapping near Int64 extremes" {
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
    key=Lpf,
    f=(t, _) => t,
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
  assert_true(rev_trace.value_at(@time.Rational(max_val, 1L)).is_absent())
  assert_true(rev_trace.value_before(@time.Rational(min_val, 1L)).is_absent())

  let ramp2_id = @identity.PatternNodeId::from_string("ramp2")
  let ramp2 : @pattern.PatternDoc[@pattern.ControlMap] = @pattern.PatternDoc::continuous(
    id=ramp2_id,
    key=Lpf,
    f=(t, _) => t,
    signature="t",
    source=Some(source),
  )
  let seq_doc = @pattern.PatternDoc::merge_control(
    id=merge_id,
    left=note,
    right=@pattern.PatternDoc::sequence(id=seq_id, docs=[ramp, ramp2]),
  )
  let seq_snap = seq_doc.lower_tracked()
  let events = seq_snap.query_for_entry(
    0,
    @pattern.TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(1)),
  )
  let seq_reader = events[0].controls().reader(Lpf).unwrap()
  assert_true(seq_reader(max_val, 1L).is_absent())
  assert_true(seq_reader(min_val, 1L).is_absent())
}
