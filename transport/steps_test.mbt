///|
fn expect_layout_error(
  expected : @transport.StepLayoutError,
  build : () -> Unit raise @transport.StepLayoutError,
) -> Unit raise {
  try build() catch {
    error => assert_eq(error, expected)
  } noraise {
    _ => fail("invalid loop accepted")
  }
}

///|
test "loop length and timing errors identify the original request" {
  let rate = @transport.StepRate(steps=16)
  expect_layout_error(InvalidLoopLength(0L), () => {
    ignore(@transport.StepLayout(loop_length=0, step_rate=rate))
  })
  expect_layout_error(InvalidLoopLength(65537L), () => {
    ignore(@transport.StepLayout(loop_length=65537, step_rate=rate))
  })
  expect_layout_error(InvalidRate(0, 1), () => {
    ignore(@transport.StepLayout::per_cycle(steps_per_cycle=0, cycles=2))
  })
  for cycles in [0, -2] {
    expect_layout_error(InvalidLoopLength(8L * cycles.to_int64()), () => {
      ignore(@transport.StepLayout::per_cycle(steps_per_cycle=8, cycles~))
    })
  }
  expect_layout_error(InvalidRate(-1, 1), () => {
    ignore(@transport.StepLayout::per_cycle(steps_per_cycle=-1))
  })
  expect_layout_error(InvalidLoopLength(4294967296L), () => {
    ignore(
      @transport.StepLayout::per_cycle(steps_per_cycle=65536, cycles=65536),
    )
  })
  expect_layout_error(InvalidLoopLength(0L), () => {
    let pattern : Array[Int32?] = []
    ignore(@transport.Steps::over(pattern[:], cycles=1))
  })
}

///|
test "writing a short pattern reserves silent steps and keeps a private copy" {
  let hi_hat_pattern = [Some(1), None, Some(2), None, Some(3), None, None]
  let sixteenths = @transport.StepRate(steps=16)
  let hi_hat = @transport.Steps(hi_hat_pattern[:], sixteenths, max_steps=16)
  let view = @transport.LoopView(hi_hat)
  let initial = view.read()
  hi_hat_pattern[0] = None
  assert_eq(hi_hat[0], Some(1))
  assert_eq(hi_hat.max_steps(), 16)
  assert_eq(hi_hat.length(), 7)
  assert_eq(hi_hat.step_rate(), sixteenths)
  assert_eq(hi_hat.set_loop_length(16), Accepted)
  for step in 7..<16 {
    assert_true(hi_hat[step] is None)
  }
  hi_hat[0] = Some(4)
  hi_hat[12] = Some(5)
  assert_eq(initial.length(), 7)
  assert_eq(initial[0], Some(4))
  assert_true(hi_hat_pattern[0] is None)
  assert_eq(hi_hat.set_loop_length(3), Accepted)
  assert_eq(hi_hat.set_loop_length(0), TooShort)
  assert_eq(hi_hat.set_loop_length(-1), TooShort)
  assert_eq(hi_hat.set_loop_length(17), TooLong)
  assert_eq(hi_hat.length(), 3)
  assert_eq(view.read().to_owned(), [Some(4), None, Some(2)])
  assert_eq([ for i, hit in hi_hat => (i, hit) ], [
    (0, Some(4)),
    (1, None),
    (2, Some(2)),
  ])
  assert_eq(hi_hat.set_loop_length(16), Accepted)
  assert_eq(hi_hat[12], Some(5))
}

///|
test "only a valid loop can call the generator, once for every reserved step" {
  let rate = @transport.StepRate(steps=12)
  let shape = @transport.StepLayout(loop_length=3, step_rate=rate)
  let calls = []
  let hit_at = (step : Int32) => {
    calls.push(step)
    Some(step)
  }
  for
    (limit, error) in [
      (0, @transport.InvalidCapacity(0)),
      (-1, InvalidCapacity(-1)),
      (2, LoopTooLong(3, 2)),
      (65537, InvalidCapacity(65537)),
    ] {
    expect_layout_error(error, () => {
      ignore(@transport.Steps::generate(shape, max_steps=limit, hit_at))
    })
  }
  let pattern = [Some(1), None, Some(2)]
  expect_layout_error(LoopTooLong(3, 2), () => {
    ignore(@transport.Steps(pattern[:], rate, max_steps=2))
  })
  expect_layout_error(InvalidLoopLength(0L), () => {
    ignore(@transport.Steps(pattern[:0], rate, max_steps=3))
  })
  assert_eq(calls, [])
  let fill = @transport.Steps::generate(shape, max_steps=5, hit_at)
  assert_eq(calls, [0, 1, 2, 3, 4])
  assert_eq(fill.length(), 3)
  assert_eq(fill.set_loop_length(5), Accepted)
  assert_eq(fill[4], Some(4))
  let exact = @transport.Steps::generate(shape, hit_at)
  assert_eq(calls, [0, 1, 2, 3, 4, 0, 1, 2])
  assert_eq(exact.max_steps(), 3)
}

///|
test "the last step is visible at every loop length up to the storage limit" {
  let layout = @transport.StepLayout(
    loop_length=1,
    step_rate=@transport.StepRate(steps=16),
  )
  let notes = @transport.Steps::generate(
    layout,
    max_steps=@transport.MAX_STEPS,
    index => Some(index),
  )
  let view = @transport.LoopView(notes)
  for length in 1..<=@transport.MAX_STEPS {
    assert_eq(notes.set_loop_length(length), Accepted)
    let loop_steps = view.read()
    assert_eq(loop_steps.length(), length)
    assert_eq(loop_steps[length - 1], Some(length - 1))
  }
}

///|
test "panic reading a step hidden by a shorter loop" {
  let steps = @transport.Steps::over([Some(1), None], cycles=1)
  ignore(steps.set_loop_length(1))
  ignore(steps[1])
}

///|
test "panic editing spare storage before extending the loop" {
  let steps = @transport.Steps(
    [Some(1)],
    @transport.StepRate(steps=16),
    max_steps=16,
  )
  steps[1] = Some(2)
}
