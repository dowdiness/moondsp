///|
fn pure_grid(
  tempo : @transport.Tempo,
  shape : @step_score.GridShape,
) -> @step_score.StepScore noraise {
  // The original non-raising function type must still accept from_grid.
  let build : (@transport.Tempo, @step_score.GridShape, (Int32) -> @sound.Drum?) -> @step_score.StepScore = @step_score.StepScore::from_grid
  build(tempo, shape, i => if i == 2 { Some(Sd) } else { None })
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
      guard @sound.Drum::parse(names[i]) is Some(drum) else {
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
  assert_eq(score.drums().to_owned(), [None, None, Some(Sd), None, None, None])
  assert_eq(score.tempo().bpm(), 137.5)
  assert_eq(score.shape().steps_per_cycle(), 3)
  assert_eq(score.shape().cycles().count(), 2)
}

///|
test "from_grid preserves fallible callback results and concrete errors" {
  let tempo = @transport.Tempo(120.0)
  let shape = @step_score.GridShape(steps_per_cycle=3, cycles=2)
  let names = ["bd", "~", "hh", "sd", "~", "oh"]
  let score = named_grid(tempo, shape, names[:])
  assert_eq(score.drums().to_owned(), [
    Some(Bd),
    None,
    Some(Hh),
    Some(Sd),
    None,
    Some(Oh),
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
