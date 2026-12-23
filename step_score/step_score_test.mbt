///|
fn pure_grid(
  tempo : @transport.Tempo,
  shape : @step_score.GridShape,
) -> @step_score.StepScore noraise {
  // The original non-raising function type must still accept from_grid.
  let build : (
    @transport.Tempo,
    @step_score.GridShape,
    (Int32) -> @sound.Instrument?,
  ) -> @step_score.StepScore = @step_score.StepScore::from_grid
  build(tempo, shape, i => {
    if i == 2 {
      Some(@sound.Instrument::snare())
    } else {
      None
    }
  })
}

///|
priv suberror UnknownDrum {
  UnknownDrum(Int32, String)
}

///|
fn named_grid(
  tempo : @transport.Tempo,
  shape : @step_score.GridShape,
  names : ArrayView[String],
) -> @step_score.StepScore raise UnknownDrum {
  @step_score.StepScore::from_grid(tempo, shape, i => {
    if names[i] == "~" {
      None
    } else {
      guard @sound.Catalog::standard().instrument(names[i][:]) is Some(drum) else {
        raise UnknownDrum(i, names[i])
      }
      Some(drum)
    }
  })
}

///|
test "from_grid preserves non-raising calls and function values" {
  let score = pure_grid(
    @transport.Tempo(137.5),
    @step_score.GridShape(steps_per_cycle=3, cycles=2),
  )
  assert_eq(score.drums().to_owned(), [
    None,
    None,
    Some(@sound.Instrument::snare()),
    None,
    None,
    None,
  ])
  assert_eq(score.tempo().bpm(), 137.5)
  assert_eq(score.shape().steps_per_cycle, 3)
  assert_eq(score.shape().cycles.count(), 2)
}

///|
test "from_grid preserves fallible callback results and concrete errors" {
  let tempo = @transport.Tempo(120.0)
  let shape = @step_score.GridShape(steps_per_cycle=3, cycles=2)
  let names = ["bd", "~", "hh", "sd", "~", "oh"]
  let score = named_grid(tempo, shape, names[:])
  assert_eq(score.drums().to_owned(), [
    Some(@sound.Instrument::kick()),
    None,
    Some(@sound.Instrument::closed_hat()),
    Some(@sound.Instrument::snare()),
    None,
    Some(@sound.Instrument::open_hat()),
  ])
  for bad_index in [0, 4, 5] {
    let invalid = names.copy()
    invalid[bad_index] = "missing"
    let error : UnknownDrum? = try {
      ignore(named_grid(tempo, shape, invalid[:]))
      None
    } catch {
      e => Some(e)
    }
    guard error is Some(UnknownDrum(index, name)) else {
      fail("accepted an unknown drum at slot \{bad_index}")
    }
    assert_eq(index, bad_index)
    assert_eq(name, "missing")
  }
}

///|
test "two bars of eight steps keep their subdivision when sent to the transport" {
  let drums : Array[@sound.Instrument?] = [
    for i in 0..<16 => {
      if i % 8 == 0 {
        Some(@sound.Instrument::kick())
      } else {
        None
      }
    }
  ]
  let score = @step_score.StepScore(@transport.Tempo(120.0), drums[:], cycles=2)
  let steps = score.to_steps()
  assert_eq(steps.step_rate(), @transport.StepRate(steps=8))
  assert_eq(steps.length(), 16)
  assert_eq(steps.set_loop_length(7), Accepted)
  steps[0] = None
  assert_eq(score.shape().slot_count(), 16)
  assert_eq(score.shape().cycles.count(), 2)
  assert_eq(score.shape().steps_per_cycle, 8)
  assert_eq(score.drums()[0], Some(@sound.Instrument::kick()))
}

///|
test "only a score requires equal subdivisions and at most 64 slots" {
  let tempo = @transport.Tempo(120.0)
  let drums : Array[@sound.Instrument?] = Array::make(65, None)
  let cases : Array[(Int32, Int32, @step_score.GridError)] = [
    (0, 0, InvalidCycleCount(0)),
    (0, 1, InvalidSlotCount(0)),
    (7, 2, UnevenSlotCount(7, 2)),
    (65, 1, SlotLimitExceeded(65L, 64)),
  ]
  for (slots, cycles, expected) in cases {
    try @step_score.StepScore(tempo, drums[:slots], cycles~) catch {
      actual => assert_eq(actual, expected)
    } noraise {
      _ => fail("invalid score accepted")
    }
  }
  for count in 1..<=@step_score.MAX_STEPS {
    for cycles in 1..<=count {
      if count % cycles == 0 {
        let score = @step_score.StepScore(tempo, drums[:count], cycles~)
        let loop_steps = score.to_steps()
        assert_eq(loop_steps.length(), count)
        assert_eq(
          loop_steps.step_rate(),
          @transport.StepRate(steps=count / cycles),
        )
      }
    }
  }
  assert_eq(@transport.Steps::over(drums[:7], cycles=2).length(), 7)
  assert_eq(@transport.Steps::over(drums[:65], cycles=1).length(), 65)
}
