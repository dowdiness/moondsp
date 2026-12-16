///|
test "externally started note on a retained scheduler pool" {
  let fixture = route_fixture(1, [0], stray=None)
  fixture.sched.queue_playback_snapshot(route_doc(0))
  let out = @moondsp.StereoBuffer::filled(128)
  assert_true(fixture.sched.process(output=out.mut_view()) is Completed)
  let pool = fixture.pools[0]
  guard pool.note_following(
      0.75,
      value=(_, _) => @control.ControlValue::absent(),
      signals=s => {
        @moondsp.FollowSource::bind(s, tracks=(_, k) => k is Gain, sample=(v, _) => {
          @control.ControlValue(v)
        })
      },
    )
    is Started(h) else {
    abort("onset")
  }
  assert_true(fixture.sched.process(output=out.mut_view()) is Completed)
  assert_eq(pool.followed_value(h, 0).unwrap_or(-1.0), 0.75)
}
