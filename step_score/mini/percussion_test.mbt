///|
fn drum_names(score : @step_score.StepScore) -> Array[String?] {
  [
    for drum in score.drums() => drum.map(drum => drum.name())
  ]
}

///|
fn sequenced_drums(
  grid : @step_score.StepScore,
  through_frame : Int32,
) -> Array[(Int32, String)] raise {
  let sequencer = @transport.Sequencer(
    grid.to_steps(),
    grid.tempo(),
    sample_rate=@transport.SampleRate(48000.0),
  )
  sequencer.start()
  let onsets = []
  for frame = 0; frame <= through_frame; frame = frame + 127 {
    let block = @transport.BlockFrames((through_frame - frame + 1).min(127))
    assert_true(sequencer.begin_block(block) is None)
    while sequencer.next_onset() is Some(drum) {
      onsets.push((frame + sequencer.onset_offset(), drum.name()))
    }
  }
  onsets
}

///|
test "a two-cycle Mini drum grid survives emission and plays across both cycles" {
  let grid = @mini.lower_drums(
    "bpm(120); s(\"bd ~ ~ ~ sd ~ ~ ~\").slow(2)",
    steps_per_cycle=4,
    cycles=2,
  )
  let round_trip = @mini.lower_drums(
    @mini.emit_drums(grid),
    steps_per_cycle=4,
    cycles=2,
  )
  assert_eq(round_trip.steps_per_cycle(), 4)
  assert_eq(round_trip.cycles(), 2)
  assert_eq(drum_names(round_trip), [
    Some("bd"),
    None,
    None,
    None,
    Some("sd"),
    None,
    None,
    None,
  ])
  assert_eq(sequenced_drums(round_trip, 192000), [
    (0, "bd"),
    (96000, "sd"),
    (192000, "bd"),
  ])
}

///|
test "capture repeats the requested prefix, excluding the event at its right edge" {
  let score = @mini.lower_drums(
    "bpm(120); s(\"bd ~ sd\").slow(3)",
    steps_per_cycle=1,
    cycles=2,
  )
  assert_eq(drum_names(score), [Some("bd"), None])
  assert_eq(sequenced_drums(score, 384000), [
    (0, "bd"),
    (192000, "bd"),
    (384000, "bd"),
  ])
}

///|
test "offline capture accepts sparse weighted onsets across a long grid" {
  let score = @mini.lower_drums("s(\"bd ~@15\")", steps_per_cycle=1, cycles=64)
  assert_eq(drum_names(score), Array::make(64, Some("bd")))
}

///|
test "a finite prefix can be captured from a pattern too long for live looping" {
  let score = @mini.lower_drums(
    "s(\"bd\").slow(2048)",
    steps_per_cycle=1,
    cycles=2,
  )
  assert_eq(drum_names(score), [Some("bd"), None])
}

///|
test "an expensive query is refused before its events are put on the grid" {
  try
    @mini.lower_drums("s(\"bd*1000\").fast(100)", steps_per_cycle=16, cycles=1)
  catch {
    @mini.InvalidScore(OverLimit(PatternExpansion(detail))) =>
      assert_eq(detail.metric, Work)
    other => fail("expected query work refusal, got \{Repr(other)}")
  } noraise {
    _ => fail("accepted an oversized query")
  }
}

///|
test "a trailing all-rest cycle stays visible and consumes one full cycle" {
  let grid = @mini.lower_drums(
    "bpm(120); s(\"bd ~ ~ ~ ~ ~ ~ ~\").slow(2)",
    steps_per_cycle=4,
    cycles=2,
  )
  let emitted = @mini.emit_drums(grid)
  assert_true(emitted.contains("s(\"bd ~ ~ ~ ~ ~ ~ ~\").slow(2)"))
  let round_trip = @mini.lower_drums(emitted, steps_per_cycle=4, cycles=2)
  assert_eq(sequenced_drums(round_trip, 192000), [(0, "bd"), (192000, "bd")])
}

///|
test "a dense four-cycle percussion grid fits the 64-slot bound and round trips" {
  let grid = @mini.lower_drums("s(\"bd*16\")", steps_per_cycle=16, cycles=4)
  let round_trip = @mini.lower_drums(
    @mini.emit_drums(grid),
    steps_per_cycle=16,
    cycles=4,
  )
  assert_eq(drum_names(round_trip), Array::make(64, Some("bd")))
}

///|
test "a subdivision off the grid in the second cycle is refused at its absolute onset" {
  try
    @mini.lower_drums(
      "s(\"bd ~ ~ ~ ~ [sd ~ hh] ~ ~\").slow(2)",
      steps_per_cycle=4,
      cycles=2,
    )
  catch {
    @mini.OffGridOnset(at) => assert_eq(at, @time.Rational(17L, 12L))
    other => fail("expected off-grid onset, got \{Repr(other)}")
  } noraise {
    _ => fail("off-grid second cycle was accepted")
  }
}

///|
test "overlapping drum triggers in the second cycle report the full loop index" {
  try
    @mini.lower_drums(
      "s(\"bd ~ ~ ~ sd ~ ~ ~\").slow(2) + s(\"~ ~ ~ ~ hh ~ ~ ~\").slow(2)",
      steps_per_cycle=4,
      cycles=2,
    )
  catch {
    @mini.StepCollision(step) => assert_eq(step, 4)
    other => fail("expected second-cycle collision, got \{Repr(other)}")
  } noraise {
    _ => fail("colliding second-cycle triggers were accepted")
  }
}

///|
test "empty or oversized cycle counts are rejected before building a grid" {
  for cycles in [-1, 0, 5, 2147483647] {
    try @mini.lower_drums("s(\"bd\")", steps_per_cycle=16, cycles~) catch {
      @mini.InvalidCycleCount(count, steps) =>
        assert_eq((count, steps), (cycles, 16))
      other => fail("expected invalid cycle count, got \{Repr(other)}")
    } noraise {
      _ => fail("accepted \{cycles} cycles of 16 steps")
    }
  }
}

///|
test "a hardware drum table cannot be split into unequal cycles" {
  let table : Array[@sound.Drum?] = [None, None, None]
  let tempo = @transport.Tempo(120.0)
  try @step_score.StepScore(tempo, table[:], cycles=2) catch {
    @step_score.InvalidStepCount => ()
  } noraise {
    _ => fail("accepted three slots over two cycles")
  }
}

///|
test "an editable two-cycle table does not alter the original captured grid" {
  let bd = @sound.Drum::parse("bd").unwrap()
  let table = [Some(bd), None, Some(bd), None]
  let grid = @step_score.StepScore(@transport.Tempo(120.0), table[:], cycles=2)
  table[0] = None
  let editable = grid.to_steps()
  editable[2] = None
  assert_eq(grid.steps_per_cycle(), 2)
  assert_eq(sequenced_drums(grid, 192000), [
    (0, "bd"),
    (96000, "bd"),
    (192000, "bd"),
  ])
}

///|
test "a Mini drum grid survives emission and plays the expected samples across wrap" {
  let grid = @mini.lower_drums(
    "bpm(120); s(\"bd ~ sd ~\")",
    steps_per_cycle=4,
    cycles=1,
  )
  let round_trip = @mini.lower_drums(
    @mini.emit_drums(grid),
    steps_per_cycle=4,
    cycles=1,
  )
  let expected = [Some("bd"), None, Some("sd"), None]
  assert_eq(drum_names(grid), expected)
  assert_eq(drum_names(round_trip), expected)
  assert_eq(sequenced_drums(round_trip, 96000), [
    (0, "bd"),
    (48000, "sd"),
    (96000, "bd"),
  ])
}

///|
test "all-rest percussion keeps grid length and effective decimal tempo" {
  let grid = @mini.lower_drums(
    "bpm(0.001); s(\"~ ~ ~ ~\")",
    steps_per_cycle=4,
    cycles=1,
  )
  let round_trip = @mini.lower_drums(
    @mini.emit_drums(grid),
    steps_per_cycle=4,
    cycles=1,
  )
  assert_eq(round_trip.tempo().bpm(), 0.001)
  assert_eq(drum_names(round_trip), [None, None, None, None])
}

///|
test "the densest supported grid can be emitted and lowered again" {
  let bd = @sound.Drum::parse("bd").unwrap()
  let sd = @sound.Drum::parse("sd").unwrap()
  let drums = [
    for i in 0..<@step_score.MAX_STEPS => Some(if i % 2 == 0 { bd } else { sd })
  ]
  let grid = @step_score.StepScore(@transport.Tempo(137.125), drums[:])
  let round_trip = @mini.lower_drums(
    @mini.emit_drums(grid),
    steps_per_cycle=@step_score.MAX_STEPS,
    cycles=1,
  )
  assert_eq(round_trip.tempo().bpm(), 137.125)
  assert_eq(drum_names(round_trip), drum_names(grid))
}

///|
test "triplets cannot silently round onto a four-step grid" {
  try @mini.lower_drums("s(\"bd hh sd\")", steps_per_cycle=4, cycles=1) catch {
    @mini.OffGridOnset(at) => assert_eq(at, @time.Rational(1L, 3L))
    other => fail("expected off-grid onset, got \{Repr(other)}")
  } noraise {
    _ => fail("off-grid pattern was accepted")
  }
}

///|
test "simultaneous drums cannot replace one another in a single cell" {
  try
    @mini.lower_drums("s(\"bd\") + s(\"sd\")", steps_per_cycle=4, cycles=1)
  catch {
    @mini.StepCollision(step) => assert_eq(step, 0)
    other => fail("expected a collision, got \{Repr(other)}")
  } noraise {
    _ => fail("colliding hits were accepted")
  }
}

///|
test "drum controls are refused even when an automation starts without a value" {
  for
    source in [
      "s(\"bd\").gain(0.5)", "s(\"bd\").gain(sine)", "s(\"bd\").gain(\"~ 0.5\")",
    ] {
    try @mini.lower_drums(source, steps_per_cycle=4, cycles=1) catch {
      @mini.UnsupportedControl(Gain, at) =>
        assert_eq(at, @time.Rational(0L, 1L))
      other =>
        fail("expected unsupported gain in \{source}, got \{Repr(other)}")
    } noraise {
      _ => fail("gain was dropped from \{source}")
    }
  }
}

///|
test "unsupported scores and invalid grid sizes are refused" {
  let refusals : Array[(String, Int32, @mini.LoweringError)] = [
    ("s(\"bd\")", 0, InvalidStepCount(0)),
    (
      "s(\"bd\")",
      @step_score.MAX_STEPS + 1,
      InvalidStepCount(@step_score.MAX_STEPS + 1),
    ),
    (
      "song(section(\"a\", 1, s(\"bd\")), part(\"a\", \"a\"))",
      4,
      UnsupportedSong,
    ),
    ("delay(0.5); s(\"bd\")", 4, UnsupportedDelay),
    (
      "note(\"C4\")",
      4,
      UnsupportedSound(
        Note(@sound.Instrument::default(), pitch=60.0),
        @time.Rational(0L, 1L),
      ),
    ),
  ]
  for case in refusals {
    let (source, steps_per_cycle, expected) = case
    try @mini.lower_drums(source, steps_per_cycle~, cycles=1) catch {
      refused => assert_eq(refused, expected)
    } noraise {
      _ =>
        fail(
          "unsupported score or grid was accepted: \{source}, \{steps_per_cycle} steps",
        )
    }
  }
}
