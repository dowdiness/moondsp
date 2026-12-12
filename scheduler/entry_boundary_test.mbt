///|
test "a prepared entry switch is audible at its rounded sample inside the block" {
  let (sched, _, output) = transport_fixture()
  let left = output.left()
  // One source cycle lasts 128.5 samples. The edit arrives at sample 128.
  let period = @time.Rational(257L, 192000L)
  let note = @pattern.PatternDoc::pure(
    id=@identity.PatternNodeId::from_string("entry:value"),
    value=played(@pattern.ControlMap::empty()),
  )
  let old = note
    .slow(
      id=@identity.PatternNodeId::from_string("entry:slow"),
      factor=@pattern.TimeScale::new(period).unwrap(),
    )
    .filter_map(id=@identity.PatternNodeId::from_string("entry"), f=_ => None)
    .lower()
  let next = note
    .slow(
      id=@identity.PatternNodeId::from_string("entry"),
      factor=@pattern.TimeScale::new(period).unwrap(),
    )
    .lower()
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(old.looping().unwrap()),
  )
  assert_true(sched.process(output=output.mut_view()) is Completed)
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(next.looping().unwrap()),
  )
  assert_true(sched.process(output=output.mut_view()) is Completed)
  assert_eq(left.get(0), 0.0)
  assert_true(left.get(1) > 0.0)
  assert_eq(sched.active_note_count(), 1)
}
