///|
let quarter : @dsp.PhaseStep = @dsp.PhaseStep::from_float_turns(0.25)

///|
let eighth : @dsp.PhaseStep = @dsp.PhaseStep::from_float_turns(0.125)

///|
fn played(
  lfo : @dsp.Lfo,
  count : Int32,
  step~ : @dsp.PhaseStep,
) -> Array[Float] {
  Array::makei(count, _ => lfo.tick(step~))
}

///|
let shapes : Array[@dsp.LfoShape] = [Sine, Triangle, RandomWalk, RandomSteps]

///|
test "a sine and a triangle start at 0 and go up" {
  let sine = played(@dsp.Lfo(Sine), 5, step=quarter)
  // The table of sines is rounded.
  for i, wanted in ([0.0, 1.0, 0.0, -1.0, 0.0] : Array[Float]) {
    assert_true((sine[i] - wanted).abs() < 1.0e-6)
  }
  assert_eq(played(@dsp.Lfo(Triangle), 9, step=eighth), [
    0.0, 0.5, 1.0, 0.5, 0.0, -0.5, -1.0, -0.5, 0.0,
  ])
}

///|
test "a held value is new at the start of each cycle, and stays at 0 Hz" {
  let lfo = @dsp.Lfo(RandomSteps, seed=7)
  let heard = played(lfo, 9, step=quarter)
  let (a, b, c) = (heard[0], heard[4], heard[8])
  assert_true(a != b && b != c)
  assert_eq(heard, [a, a, a, a, b, b, b, b, c])
  let still = @dsp.PhaseStep::from_float_turns(0.0)
  assert_eq(played(lfo, 5, step=still), [c, c, c, c, c])
}

///|
test "a random walk goes from 0 to one random value after the other" {
  // With the same seed, these are the values that are held.
  let held = played(@dsp.Lfo(RandomSteps, seed=7), 5, step=quarter)
  let (a, b) = (held[0], held[4])
  // 3t² − 2t³ at a quarter, a half and three quarters of the way.
  let to = (from : Float, to : Float) => {
    let parts : Array[Float] = [0.0, 0.15625, 0.5, 0.84375]
    parts.map(part => from + (to - from) * part)
  }
  assert_eq(
    played(@dsp.Lfo(RandomWalk, seed=7), 9, step=quarter),
    [..to(0.0, a), ..to(a, b), b],
  )
}

///|
test "a random walk never jumps" {
  let lfo = @dsp.Lfo(RandomWalk, seed=3)
  let step = @dsp.PhaseStep::from_float_turns(0.001)
  let mut last = lfo.tick(step~)
  for _ in 0..<20000 {
    let next = lfo.tick(step~)
    // At most 2 in a cycle, and one and a half times as steep in the middle.
    assert_true((next - last).abs() <= 0.00301)
    last = next
  }
}

///|
test "another rate changes how fast an lfo goes on, not where it is" {
  let lfo = @dsp.Lfo(Triangle)
  assert_eq(played(lfo, 2, step=eighth), [0.0, 0.5])
  assert_eq(played(lfo, 2, step=quarter), [1.0, 0.0])
  // It holds still at 0 Hz.
  let still = @dsp.PhaseStep::from_float_turns(0.0)
  assert_eq(played(lfo, 3, step=still), [-1.0, -1.0, -1.0])
  // A rate below 0 is as one above it.
  let back = @dsp.PhaseStep::from_float_turns(-0.125)
  for shape in shapes {
    assert_eq(
      played(@dsp.Lfo(shape, seed=3), 20, step=back),
      played(@dsp.Lfo(shape, seed=3), 20, step=eighth),
    )
  }
}

///|
test "prop: an lfo stays within its range at any rate" {
  @qc.quick_check_fn(
    (made : (UInt32, Int32)) => {
      let (seed, rate) = made
      let step = @dsp.PhaseStep::from_float_turns(
        Float::from_int(rate % 1000) / 2001.0,
      )
      shapes.all(shape => {
        let samples = played(@dsp.Lfo(shape, seed~), 500, step~)
        samples.all(sample => {
          let positive = @dsp.unipolar(sample)
          sample.abs() <= 1.0 && positive >= 0.0 && positive <= 1.0
        })
      })
    },
    max_success=200,
  )
}

///|
test "reset starts again, a copy goes on alike, and fill is tick after tick" {
  for shape in shapes {
    let lfo = @dsp.Lfo(shape, seed=5)
    let first = played(lfo, 19, step=eighth)
    let copy = @dsp.Lfo(shape, seed=99)
    copy.copy_state_from(lfo)
    let next = played(lfo, 19, step=eighth)
    assert_eq(played(copy, 19, step=eighth), next)
    lfo.reset()
    let block = @dsp.AudioBuffer::filled(19)
    lfo.fill(block.mut_view(), step=eighth)
    assert_eq(Array::makei(19, i => block.get(i)), first)
  }
}

///|
test "seeds beside each other give values that have nothing to do with each other" {
  let first = Array::makei(200, seed => {
    played(
      @dsp.Lfo(RandomSteps, seed=seed.reinterpret_as_uint()),
      2,
      step=@dsp.PhaseStep::from_float_turns(0.499),
    )[0].to_double()
  })
  // Two independent values in [-1, 1] are 2/3 apart in the mean.
  let mut apart = 0.0
  for i in 1..<200 {
    assert_true(first[i] != first[i - 1])
    apart += (first[i] - first[i - 1]).abs() / 199.0
  }
  assert_true((apart - 2.0 / 3.0).abs() < 0.12)
}

///|
test "unipolar goes from 0 to 1" {
  assert_eq(([-1.0, -0.5, 0.0, 1.0] : Array[Float]).map(@dsp.unipolar), [
    0.0, 0.25, 0.5, 1.0,
  ])
}
