///|
fn delay_line(
  capacity : Int32,
  delay_samples : Int32,
  feedback~ : Double = 0.0,
) -> @dsp.DelayLine raise {
  @dsp.DelayLine(
    @dsp.DelaySamples(samples=delay_samples, capacity~),
    feedback=@dsp.FeedbackAmount(feedback),
  )
}

///|
test "delay line delays impulse by delay_samples" {
  let delay = delay_line(8, 3)
  assert_true(delay.tick(1.0) == 0.0)
  assert_true(delay.tick(0.0) == 0.0)
  assert_true(delay.tick(0.0) == 0.0)
  assert_true(delay.tick(0.0) == 1.0)
  assert_true(delay.tick(0.0) == 0.0)
}

///|
test "property: feedback rounds after summing with binary32 input" {
  @qc.quick_check_fn_error((seed : UInt32) => {
    let tap = Float::from_int(1 + (seed % 1024U).reinterpret_as_int())
    let feedback = 0.5 + 1.0 / 67108864.0
    let input = tap * -0.5
    let early = input + Float::from_double(tap.to_double() * feedback)
    let late = Float::from_double(
      input.to_double() + tap.to_double() * feedback,
    )
    assert_not_eq(early, late)
    let line = delay_line(1, 1, feedback~)
    ignore(line.tick(tap))
    ignore(line.tick(input))
    assert_eq(line.tick(0.0), late)
  })
}

///|
test "delay with zero delay_samples is passthrough" {
  let delay = delay_line(8, 0)
  assert_true(delay.tick(0.5) == 0.5)
  assert_true(delay.tick(0.7) == 0.7)
  delay.set_delay_samples(@dsp.DelaySamples(samples=1, capacity=8))
  assert_eq(delay.tick(0.0), 0.7)
}

///|
test "delay history overflows without clipping and reset discards nonfinite echoes" {
  let delay = delay_line(1, 1, feedback=0.5)
  assert_eq(delay.tick(3.0e38), 0.0)
  assert_eq(delay.tick(3.0e38), 3.0e38)
  delay.set_feedback(@dsp.FeedbackAmount(0.0))
  assert_eq(delay.tick(0.0), Float::from_double(@double.infinity))
  assert_true(delay.tick(0.0).is_nan()) // infinity * zero feedback
  delay.reset()
  assert_eq(delay.tick(1.0), 0.0)
  assert_eq(delay.tick(0.0), 1.0)
}

///|
test "delay with max delay_samples uses full buffer" {
  let delay = delay_line(4, 4)
  assert_true(delay.tick(1.0) == 0.0)
  assert_true(delay.tick(0.0) == 0.0)
  assert_true(delay.tick(0.0) == 0.0)
  assert_true(delay.tick(0.0) == 0.0)
  assert_true(delay.tick(0.0) == 1.0)
}

///|
test "delay feedback accumulates energy" {
  let delay = delay_line(2, 1, feedback=0.5)
  let first = delay.tick(1.0)
  assert_true(first == 0.0)
  let second = delay.tick(0.0)
  assert_true(second == 1.0)
  let third = delay.tick(0.0)
  assert_true((third - 0.5).abs() < 0.000001)
}

///|
test "delay set_delay_samples changes delay mid-stream" {
  let delay = delay_line(8, 2)
  ignore(delay.tick(1.0))
  ignore(delay.tick(0.0))
  assert_true(delay.tick(0.0) == 1.0)
  delay.set_delay_samples(@dsp.DelaySamples(samples=1, capacity=8))
  ignore(delay.tick(0.5))
  assert_true(delay.tick(0.0) == 0.5)
}

///|
test "delay reset returns silence for unwritten samples" {
  let delay = delay_line(4, 1, feedback=0.5)
  ignore(delay.tick(1.0))
  ignore(delay.tick(0.0))
  delay.reset()
  assert_true(delay.tick(0.0) == 0.0)
  assert_true(delay.tick(0.0) == 0.0)
}

///|
test "delay reset keeps configured delay and feedback" {
  let delay = delay_line(8, 3, feedback=0.25)
  ignore(delay.tick(1.0))
  delay.reset()
  assert_eq(delay.delay_samples(), 3)
  assert_eq(delay.feedback(), 0.25)
  assert_true(delay.tick(1.0) == 0.0)
  assert_true(delay.tick(0.0) == 0.0)
  assert_true(delay.tick(0.0) == 0.0)
  assert_true(delay.tick(0.0) == 1.0)
}

///|
test "delay reset silences stale wrap-around content" {
  let delay = delay_line(4, 2)
  // Fill and wrap so every physical slot holds a non-zero value.
  ignore(delay.tick(1.0))
  ignore(delay.tick(2.0))
  ignore(delay.tick(3.0))
  ignore(delay.tick(4.0))
  ignore(delay.tick(5.0))
  delay.reset()
  assert_true(delay.tick(0.0) == 0.0)
  assert_true(delay.tick(0.0) == 0.0)
  assert_true(delay.tick(0.0) == 0.0)
  assert_true(delay.tick(0.0) == 0.0)
}

///|
test "delay reset then length change still reads silence until written" {
  let delay = delay_line(8, 1, feedback=0.9)
  ignore(delay.tick(1.0))
  ignore(delay.tick(1.0))
  delay.reset()
  delay.set_delay_samples(@dsp.DelaySamples(samples=4, capacity=8))
  assert_true(delay.tick(0.5) == 0.0)
  assert_true(delay.tick(0.0) == 0.0)
  assert_true(delay.tick(0.0) == 0.0)
  assert_true(delay.tick(0.0) == 0.0)
  assert_true(delay.tick(0.0) == 0.5)
}

///|
test "delay reset blocks feedback from stale samples" {
  let delay = delay_line(4, 1, feedback=0.9)
  ignore(delay.tick(1.0))
  ignore(delay.tick(0.0))
  delay.reset()
  assert_true(delay.tick(0.0) == 0.0)
  // Without valid-range guarding, feedback would recirculate the old impulse.
  assert_true(delay.tick(0.0) == 0.0)
}

///|
enum DelayOperation {
  Tick(Float)
  Reset
  SetDelay(Int32)
}

///|
struct PhysicalDelayReference {
  mut history : Array[Float]
  mut delay_samples : Int32
  feedback : Double
}

///|
fn new_physical_delay_reference(
  delay_samples : Int32,
  feedback : Double,
) -> PhysicalDelayReference {
  { history: [], delay_samples, feedback, }
}

///|
fn physical_reference_tick(
  reference : PhysicalDelayReference,
  input : Float,
) -> Float {
  if reference.delay_samples == 0 {
    reference.history.push(input)
    input
  } else {
    let history_length = reference.history.length()
    let output = if history_length >= reference.delay_samples {
      reference.history[history_length - reference.delay_samples]
    } else {
      0.0
    }
    reference.history.push(
      Float::from_double(
        input.to_double() + output.to_double() * reference.feedback,
      ),
    )
    output
  }
}

///|
fn physical_reference_reset(reference : PhysicalDelayReference) -> Unit {
  reference.history = []
}

///|
fn assert_delay_operations(
  actual : @dsp.DelayLine,
  reference : PhysicalDelayReference,
  operations : Array[DelayOperation],
) -> Unit raise {
  for operation in operations {
    match operation {
      Tick(input) => {
        let actual_output = actual.tick(input)
        let reference_output = physical_reference_tick(reference, input)
        assert_eq(actual_output, reference_output)
      }
      Reset => {
        actual.reset()
        physical_reference_reset(reference)
      }
      SetDelay(delay_samples) => {
        actual.set_delay_samples(
          @dsp.DelaySamples(
            samples=delay_samples,
            capacity=actual.max_delay_samples(),
          ),
        )
        reference.delay_samples = delay_samples
      }
    }
  }
}

///|
test "delay reset matches physical reference across state transitions" {
  let actual = delay_line(5, 2, feedback=0.5)
  let reference = new_physical_delay_reference(2, 0.5)
  let operations : Array[DelayOperation] = [
    Tick(1.0),
    Tick(0.0),
    Tick(2.0),
    Tick(0.0),
    Tick(0.0),
    Tick(0.0),
    Reset,
    SetDelay(4),
    Tick(0.5),
    Tick(0.0),
    Tick(0.0),
    Tick(0.0),
    Tick(0.0),
    SetDelay(0),
    Tick(0.75),
    Tick(-0.25),
    Reset,
    SetDelay(1),
    Tick(0.25),
    Tick(0.0),
  ]
  assert_delay_operations(actual, reference, operations)
}

///|
test "delay reset matches physical reference at capacity one" {
  let actual = delay_line(1, 1, feedback=0.25)
  let reference = new_physical_delay_reference(1, 0.25)
  let operations : Array[DelayOperation] = [
    Tick(1.0),
    Tick(0.0),
    Reset,
    Tick(0.0),
    Reset,
    Tick(0.5),
    SetDelay(0),
    Tick(-0.25),
    SetDelay(1),
    Tick(0.0),
    Reset,
    Tick(0.0),
  ]
  assert_delay_operations(actual, reference, operations)
}
