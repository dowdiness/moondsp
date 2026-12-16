///|
/// Each material plays the base pitch and its successor evenly over a
/// period. Enumerate whole starts directly, independent of playback queries.
test "accepted cuts partition the onset stream regardless of render boundaries" {
  @qc.quick_check_fn_error(
    fn(input : (Byte, Byte, Byte, Byte, Byte)) raise {
      let before = 1 + input.0.to_int() % 8
      let after = 1 + input.1.to_int() % 8
      let cut = input.2.to_int() % 49
      let remove = cut + input.3.to_int() % 32
      let width = 1 + input.4.to_int() % 15
      let expected = []
      for
        (start, stop, pitch, period) in [
          (0, cut, 60, before),
          (cut, remove, 80, after),
        ] {
        for t in start..<stop {
          if t % (2 * period) == 0 {
            expected.push(
              (@time.Rational(t.to_int64(), 4L), pitch + t / (2 * period) % 2),
            )
          }
        }
      }
      for size in [1, width, 100] {
        let state = PlaybackState()
        let actual = []
        for
          (start, stop, snapshot) in [
            (0, cut, score([material("a", 60, before)])),
            (cut, remove, score([material("a", 80, after)])),
            (remove, 84, score([])),
          ] {
          state.queue(snapshot)
          state.commit_pending(start.to_int64(), 4L)
          for t = start; t < stop; t = t + size {
            if state.sounding_at(t.to_int64(), 4L) is Some(run) {
              let rows = []
              run.query_into(
                @pattern.TimeSpan(
                  @time.Rational(t.to_int64(), 4L),
                  @time.Rational((t + size).min(stop).to_int64(), 4L),
                ),
                onsets_only=true,
                rows,
              )
              for row in rows {
                let event = row.event()
                actual.push(
                  (
                    event.whole.unwrap().begin,
                    pitch_of(event.value).unwrap().to_int(),
                  ),
                )
              }
            }
          }
        }
        assert_eq(actual, expected)
      }
      true
    },
    max_success=200,
  )
}

///|
test "a compatible Song edit keeps section position across the cut and repeat seam" {
  for repeat in [false, true] {
    let state = PlaybackState()
    state.queue(finite_test_song(60, 4, repeat~))
    state.commit_pending(0L, 1L)
    let next = finite_test_song(70, 4, repeat~)
    assert_true(state.continues_as(next))
    state.queue(next)
    state.commit_pending(1L, 1L)
    assert_eq(
      notes(state, 1, 6),
      if repeat {
        [71, 70, 70, 71]
      } else {
        [71, 70]
      },
    )
  }
}

///|
test "accepted A B A resets age at the frozen tick but an unaccepted B does not" {
  for accepted in [true, false] {
    let state = PlaybackState()
    let a = faded_layer("a", 60, true)
    let b = faded_layer("a", 70, true)
    accept_layers(state, [a], zero)
    state.queue(PlaybackSnapshot::pattern(b.lower().looping().unwrap()))
    if accepted {
      state.commit_pending(3L, 2L)
    }
    accept_layers(state, [a], @time.Rational(3L, 2L))
    assert_eq(
      gains(state, 2),
      if accepted {
        [(60, 0.875, 0.75)]
      } else {
        [(60, 0.5, 0.375)]
      },
    )
  }
}
