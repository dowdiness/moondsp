///|
test "prop: a loop solo keeps the full loop's selected onsets across cycles" {
  let player = test_player()
  @qc.quick_check_fn_error(
    fn(seed : UInt32) raise {
      let hits = 2 + (seed % 5).reinterpret_as_int()
      let every = 2 + (seed / 5 % 3).reinterpret_as_int()
      let slow = 1 + (seed / 15 % 3).reinterpret_as_int()
      let start = (seed / 45 % 7).reinterpret_as_int()
      let phrase = "s(\"bd*\{hits} ~ sd\")"
      let source = "bpm(1000); let beat = \{phrase}; stack(\{phrase}.slow(3), beat.rev()).degradeBy(0.35).every(\{every}, rev()).slow(\{slow})"
      let cue = tracked(player, source)
      guard cue.score().info.solos() is [beat, inline] &&
        beat.name() == Some("beat") &&
        inline.name() is None else {
        fail("expected a named solo and an inline solo")
      }
      fn onsets(cue : Cue, filter : Bool?) -> Array[Int64] raise {
        let slots = FixedArray::make(512, -1L)
        let bindings = Array::make(3, -1.0)
        let mut count = 0
        player.observe_onsets(
          Some((sample, event) => {
            let named = event.write_binding_serials(bindings, 0, 1) > 0
            if sample >= start.to_int64() * 11520L &&
              (filter is None || filter == Some(named)) {
              slots[count] = sample
              count += 1
            }
          }),
        )
        defer player.observe_onsets(None)
        ignore(cue.start())
        for _ in 0..<((start + 16) * 90) {
          assert_true(player.process() is None)
        }
        assert_eq(player.rejected_notes(), 0)
        [
          for i in 0..<count => slots[i]
        ]
      }
      let expected = onsets(cue, Some(true))
      assert_false(expected.is_empty())
      assert_eq(onsets(cue.solo(beat).unwrap(), None), expected)
      assert_eq(
        onsets(cue.solo(inline).unwrap(), None),
        onsets(cue, Some(false)),
      )
    },
    max_success=50,
  )
}

///|
test "solo binds named and inline selections to the score and occurrence" {
  let player = test_player()
  let source =
    #|let beat = s("bd");
    #|song(section("a", 1, beat), section("b", 1, s("hh")),
    #|     part("verse", "a"), part("end", "b"))
  let cue = tracked(player, source)
  let copy = tracked(player, source)
  let repeats = tracked(player, source + ".repeat()")
  let solos = cue.score().info.solos()
  let parts = cue.score().info.outline()
  let beat = solos[0]
  let verse = parts[0].id
  let missing = @identity.OccurrenceId::from_string("missing")
  assert_true(copy.solo(beat) is None)
  assert_true(copy.solo(solos[1]) is None)
  assert_true(cue.solo(beat, part=(missing, 1L)) is None)
  assert_true(cue.solo(beat, part=(parts[1].id, 1L)) is None)
  assert_true(cue.solo(beat, part=(verse, 0L)) is None)
  assert_true(cue.solo(beat, part=(verse, 2L)) is None)
  assert_true(cue.solo(beat, part=(verse, 1L)) is Some(_))
  let named = repeats.score().info.solos()[0]
  assert_true(repeats.solo(named, part=(verse, 9223372036854775807L)) is None)
  let second = repeats.solo(named, part=(verse, 2L)).unwrap()
  let mut count = 0
  let mut when = 0L
  player.observe_onsets(
    Some((sample, _) => {
      count += 1
      when = sample
    }),
  )
  let (_, skipped) = second.start_skipping_leading_silence(
    max_skip_frames=192000U,
  )
  assert_true(skipped > 0L && skipped < 192000L)
  for _ in 0..<100 {
    assert_true(player.process() is None)
  }
  assert_eq(count, 1)
  assert_eq(when, 192000L)
}

///|
test "a continuing cue installs and removes its solo at the next onset" {
  let player = test_player()
  let source =
    #|bpm(1000); let kick = s("bd"); stack(kick, s("hh"))
  let full = tracked(player, source)
  let solo = full.solo(full.score().info.solos()[0]).unwrap()
  let mut heard = 0
  player.observe_onsets(Some((_, _) => heard += 1))
  ignore(full.start())
  for (cue, expected) in [(full, 2), (solo, 1), (full, 2)] {
    cue.replace()
    heard = 0
    for _ in 0..<90 {
      assert_true(player.process() is None)
    }
    assert_eq(heard, expected)
  }
}
