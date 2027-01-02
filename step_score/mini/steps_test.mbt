///|
fn drum_names(score : @step_score.StepScore) -> Array[String?] {
  [
    for drum in score.sounds() => drum.map(drum => drum.name())
  ]
}

///|
fn sequenced_drums(
  grid : @step_score.StepScore,
  through_frame : Int32,
) -> Array[(Int32, String)] raise {
  let clock = @transport.Clock::at_start(
    grid.tempo(),
    @meter.SampleRate(48000.0),
  )
  let track = @transport.Track(
    try! @transport.Steps::over(grid.sounds(), cycles=grid.shape().cycles.count),
    clock,
  )
  clock.start()
  let onsets = []
  for frame = 0; frame <= through_frame; frame = frame + 127 {
    let block = @meter.BlockFrames((through_frame - frame + 1).min(127))
    guard clock.next_block(block) is Some(blk) else { fail("expected block") }
    while track.next_hit(blk) is Some({ offset, payload: Some(drum), .. }) {
      onsets.push((frame + offset, drum.name()))
    }
  }
  onsets
}

///|
test "a two-cycle Mini drum grid survives emission and plays across both cycles" {
  let grid = @mini.lower_steps(
    "bpm(120); s(\"bd ~ ~ ~ sd ~ ~ ~\").slow(2)",
    shape=@step_score.GridShape(steps_per_cycle=4, cycles=2),
  )
  let round_trip = @mini.lower_steps(@mini.emit_steps(grid), shape=grid.shape())
  assert_eq(round_trip.shape().steps_per_cycle, 4)
  assert_eq(round_trip.shape().cycles.count, 2)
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
test "every sound of a catalog survives a round trip" {
  let catalog = @palette.Catalog::standard().add_instrument("tick")
  let sounds = catalog.sounds().to_array()
  let grid = @step_score.StepScore(
    @meter.Tempo(120.0),
    sounds.map(sound => Some(sound))[:],
    cycles=1,
  )
  let round_trip = @mini.lower_steps(
    @mini.emit_steps(grid),
    shape=grid.shape(),
    catalog~,
  )
  assert_eq(drum_names(round_trip), sounds.map(sound => Some(sound.name())))
}

///|
test "capture repeats the requested prefix, excluding the event at its right edge" {
  let score = @mini.lower_steps(
    "bpm(120); s(\"bd ~ sd\").slow(3)",
    shape=@step_score.GridShape(steps_per_cycle=1, cycles=2),
  )
  assert_eq(drum_names(score), [Some("bd"), None])
  assert_eq(sequenced_drums(score, 384000), [
    (0, "bd"),
    (192000, "bd"),
    (384000, "bd"),
  ])
}

///|
test "a slowed drum triggers only once across capture query partitions" {
  let source = "s(\"~ bd/2\")"
  let shape = @step_score.GridShape(steps_per_cycle=2, cycles=2)
  let window = @pattern.QueryWindow::for_cycles(shape.cycles)
  let wide = @notation.capture_pattern(source, window)
  let playback = @notation.parse(source)
  let partitioned : Array[@time.Rational] = []
  for quarter in 0..<8 {
    let begin = quarter.to_int64()
    let arc = @time.Span(
      @time.Rational(begin, 4L),
      @time.Rational(begin + 1L, 4L),
    )
    for event in playback.events(during=arc) {
      if event.whole.start >= arc.start && event.whole.start < arc.end {
        partitioned.push(event.whole.start)
      }
    }
  }
  assert_eq(partitioned, [@time.Rational(1L, 2L)])
  assert_eq(wide.onsets.map(hit => hit.at), partitioned)
  assert_eq(drum_names(@mini.lower_steps(source, shape~)), [
    None,
    Some("bd"),
    None,
    None,
  ])
}

///|
test "a slowed group keeps its distinct second-cycle drum onset" {
  let shape = @step_score.GridShape(steps_per_cycle=2, cycles=2)
  let score = @mini.lower_steps("s(\"~ [sd hh]/2\")", shape~)
  assert_eq(drum_names(score), [None, Some("sd"), None, Some("hh")])
}

///|
test "offline capture accepts sparse weighted onsets across a long grid" {
  let score = @mini.lower_steps(
    "s(\"bd ~@15\")",
    shape=@step_score.GridShape(steps_per_cycle=1, cycles=64),
  )
  assert_eq(drum_names(score), Array::make(64, Some("bd")))
}

///|
test "a finite prefix can be captured from a pattern too long for live looping" {
  let score = @mini.lower_steps(
    "s(\"bd\").slow(2048)",
    shape=@step_score.GridShape(steps_per_cycle=1, cycles=2),
  )
  assert_eq(drum_names(score), [Some("bd"), None])
}

///|
test "an expensive query is refused before its events are put on the grid" {
  try
    @mini.lower_steps(
      "s(\"bd*1000\").fast(100)",
      shape=@step_score.GridShape(steps_per_cycle=16, cycles=1),
    )
  catch {
    @mini.InvalidScore(OverLimit(Song(Budget(detail)))) =>
      assert_eq(detail.budget, QueryWork)
    other => fail("expected query work refusal, got \{Repr(other)}")
  } noraise {
    _ => fail("accepted an oversized query")
  }
}

///|
test "a trailing all-rest cycle stays visible and consumes one full cycle" {
  let grid = @mini.lower_steps(
    "bpm(120); s(\"bd ~ ~ ~ ~ ~ ~ ~\").slow(2)",
    shape=@step_score.GridShape(steps_per_cycle=4, cycles=2),
  )
  let emitted = @mini.emit_steps(grid)
  assert_true(emitted.contains("s(\"bd ~ ~ ~ ~ ~ ~ ~\").slow(2)"))
  let round_trip = @mini.lower_steps(emitted, shape=grid.shape())
  assert_eq(sequenced_drums(round_trip, 192000), [(0, "bd"), (192000, "bd")])
}

///|
test "a dense four-cycle percussion grid fits the 64-slot bound and round trips" {
  let grid = @mini.lower_steps(
    "s(\"bd*16\")",
    shape=@step_score.GridShape(steps_per_cycle=16, cycles=4),
  )
  let round_trip = @mini.lower_steps(@mini.emit_steps(grid), shape=grid.shape())
  assert_eq(drum_names(round_trip), Array::make(64, Some("bd")))
}

///|
test "a subdivision off the grid in the second cycle is refused at its absolute onset" {
  try
    @mini.lower_steps(
      "s(\"bd ~ ~ ~ ~ [sd ~ hh] ~ ~\").slow(2)",
      shape=@step_score.GridShape(steps_per_cycle=4, cycles=2),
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
    @mini.lower_steps(
      "s(\"bd ~ ~ ~ sd ~ ~ ~\").slow(2) + s(\"~ ~ ~ ~ hh ~ ~ ~\").slow(2)",
      shape=@step_score.GridShape(steps_per_cycle=4, cycles=2),
    )
  catch {
    @mini.StepCollision(step) => assert_eq(step, 4)
    other => fail("expected second-cycle collision, got \{Repr(other)}")
  } noraise {
    _ => fail("colliding second-cycle triggers were accepted")
  }
}

///|
test "grid admission distinguishes invalid cycles, subdivisions, and capacity" {
  let cases : Array[(Int32, Int32, @step_score.GridError)] = [
    (16, -1, InvalidCycleCount(-1)),
    (16, 0, InvalidCycleCount(0)),
    (0, 1, InvalidSubdivision(0)),
    (16, 5, SlotLimitExceeded(80L, 64)),
    (16, 2147483647, SlotLimitExceeded(34359738352L, 64)),
  ]
  for (steps_per_cycle, cycles, expected) in cases {
    try @step_score.GridShape(steps_per_cycle~, cycles~) catch {
      actual => assert_eq(actual, expected)
    } noraise {
      _ =>
        fail(
          "accepted invalid grid: \{steps_per_cycle} steps × \{cycles} cycles",
        )
    }
  }
}

///|
test "capturing rests succeeds while capturing a Song is refused explicitly" {
  let shape = @step_score.GridShape(steps_per_cycle=2, cycles=2)
  let window = @pattern.QueryWindow::for_cycles(shape.cycles)
  let silent = @notation.capture_pattern("s(\"~ ~\")", window)
  assert_eq(silent.onsets.length(), 0)
  assert_eq(drum_names(@mini.lower_steps("s(\"~ ~\")", shape~)), [
    None,
    None,
    None,
    None,
  ])
  try
    @notation.capture_pattern(
      "song(section(\"a\", 1, s(\"bd\")), part(\"a\", \"a\"))", window,
    )
  catch {
    @notation.CaptureError::UnsupportedSong => ()
    other => fail("expected unsupported Song, got \{Repr(other)}")
  } noraise {
    _ => fail("Song capture succeeded")
  }
}

///|
test "a hardware drum table cannot be split into unequal cycles" {
  let table : Array[@palette.Sound?] = [None, None, None]
  let tempo = @meter.Tempo(120.0)
  try @step_score.StepScore(tempo, table[:], cycles=2) catch {
    @step_score.UnevenSlotCount(slots, cycles) =>
      assert_eq((slots, cycles), (3, 2))
    other => fail("expected unequal cycle refusal, got \{Repr(other)}")
  } noraise {
    _ => fail("accepted three slots over two cycles")
  }
}

///|
test "an editable two-cycle table does not alter the original captured grid" {
  let bd = @palette.Catalog::standard().find("bd").unwrap()
  let table = [Some(bd), None, Some(bd), None]
  let grid = @step_score.StepScore(@meter.Tempo(120.0), table[:], cycles=2)
  table[0] = None
  let editable = try! @transport.Steps::over(
    grid.sounds(),
    cycles=grid.shape().cycles.count,
  )
  editable[2] = None
  assert_eq(grid.shape().steps_per_cycle, 2)
  assert_eq(sequenced_drums(grid, 192000), [
    (0, "bd"),
    (96000, "bd"),
    (192000, "bd"),
  ])
}

///|
test "a Mini drum grid survives emission and plays the expected samples across wrap" {
  let grid = @mini.lower_steps(
    "bpm(120); s(\"bd ~ sd ~\")",
    shape=@step_score.GridShape(steps_per_cycle=4, cycles=1),
  )
  let round_trip = @mini.lower_steps(@mini.emit_steps(grid), shape=grid.shape())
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
  let grid = @mini.lower_steps(
    "bpm(0.001); s(\"~ ~ ~ ~\")",
    shape=@step_score.GridShape(steps_per_cycle=4, cycles=1),
  )
  let round_trip = @mini.lower_steps(@mini.emit_steps(grid), shape=grid.shape())
  assert_eq(round_trip.tempo().bpm(), 0.001)
  assert_eq(drum_names(round_trip), [None, None, None, None])
}

///|
test "the densest supported grid can be emitted and lowered again" {
  let bd = @palette.Catalog::standard().find("bd").unwrap()
  let sd = @palette.Catalog::standard().find("sd").unwrap()
  let drums = [
    for i in 0..<@step_score.MAX_STEPS => Some(if i % 2 == 0 { bd } else { sd })
  ]
  let grid = @step_score.StepScore(@meter.Tempo(137.125), drums[:], cycles=1)
  let round_trip = @mini.lower_steps(@mini.emit_steps(grid), shape=grid.shape())
  assert_eq(round_trip.tempo().bpm(), 137.125)
  assert_eq(drum_names(round_trip), drum_names(grid))
}

///|
test "triplets cannot silently round onto a four-step grid" {
  try
    @mini.lower_steps(
      "s(\"bd hh sd\")",
      shape=@step_score.GridShape(steps_per_cycle=4, cycles=1),
    )
  catch {
    @mini.OffGridOnset(at) => assert_eq(at, @time.Rational(1L, 3L))
    other => fail("expected off-grid onset, got \{Repr(other)}")
  } noraise {
    _ => fail("off-grid pattern was accepted")
  }
}

///|
test "simultaneous drums cannot replace one another in a single cell" {
  try
    @mini.lower_steps(
      "s(\"bd\") + s(\"sd\")",
      shape=@step_score.GridShape(steps_per_cycle=4, cycles=1),
    )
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
    try
      @mini.lower_steps(
        source,
        shape=@step_score.GridShape(steps_per_cycle=4, cycles=1),
      )
    catch {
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
test "a control that an instrument declares is refused, not dropped" {
  let table = @palette.ControlTableBuilder()
  let hardness = table.add(
    "hardness",
    ownership=VoiceOnset,
    max=1.0,
    default=0.0,
  )
  let pressure = table.add(
    "pressure",
    ownership=VoiceFollow,
    max=1.0,
    default=0.0,
  )
  let catalog = @palette.Catalog::standard().add_instrument(
    "chime",
    controls=table.finish(),
  )
  let slot = Some(catalog.instruments().length() - 1)
  for
    row in [
      ("param(\"hardness\", 0.9)", hardness),
      ("param(\"hardness\", \"0.9\")", hardness),
      ("param(\"pressure\", sine)", pressure),
      ("param(\"pressure\", \"~ 0.9\")", pressure),
    ] {
    let (call, control) = row
    try
      @mini.lower_steps(
        "s(\"chime\").\{call}",
        shape=@step_score.GridShape(steps_per_cycle=1, cycles=1),
        catalog~,
      )
    catch {
      @mini.UnsupportedControl(found, at) => {
        assert_eq(found, control.in_bank(slot.unwrap()))
        assert_eq(at, @time.Rational(0L, 1L))
      }
      other => fail("expected an unsupported control, got \{Repr(other)}")
    } noraise {
      _ => fail("\{call} was dropped")
    }
  }
}

///|
test "unsupported score material is refused" {
  let shape = @step_score.GridShape(steps_per_cycle=4, cycles=1)
  let refusals : Array[(String, @mini.LoweringError)] = [
    ("song(section(\"a\", 1, s(\"bd\")), part(\"a\", \"a\"))", UnsupportedSong),
    ("delay(0.5); s(\"bd\")", UnsupportedDelay),
    (
      "note(\"D4\")",
      UnsupportedPitch(
        @palette.Note(@palette.default_sound, pitch=62.0),
        @time.Rational(0L, 1L),
      ),
    ),
  ]
  for (source, expected) in refusals {
    try @mini.lower_steps(source, shape~) catch {
      refused => assert_eq(refused, expected)
    } noraise {
      _ => fail("unsupported score was accepted: \{source}")
    }
  }
}
