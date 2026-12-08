///|
fn delay_line(
  capacity : Int32,
  delay_samples : Int32,
  feedback~ : Double = 0.0,
) -> @dsp.DelayLine raise {
  @dsp.DelayLine(
    @dsp.DelaySamples(delay_samples, capacity~),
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
test "property: delay history rounds at binary32 midpoints across wraps" {
  @qc.quick_check_fn_error((input : (UInt32, UInt32, UInt32)) => {
    let (a, b, seed) = input
    let capacity = 1 + (a % 16).reinterpret_as_int()
    let lag = 1 + (b % capacity.reinterpret_as_uint()).reinterpret_as_int()
    let line = delay_line(capacity, lag)
    let ulp = 1.0 / 8388608.0 // binary32 spacing in [1, 2)
    let expected = []
    for i in 0..<(3 * capacity + 6) {
      let k = (seed % 4096).reinterpret_as_int() + i
      let side = i % 3 // below, at, or above halfway
      let sign = if i % 2 == 0 { 1.0 } else { -1.0 }
      let lower = 1.0 + k.to_double() * ulp
      let x = sign * (lower + (side + 1).to_double() * ulp / 4.0)
      let up = side == 2 || (side == 1 && k % 2 == 1)
      expected.push(sign * (if up { lower + ulp } else { lower }))
      assert_eq(line.tick(x), if i < lag { 0.0 } else { expected[i - lag] })
    }
  })
}

///|
test "delay with zero delay_samples is passthrough" {
  let delay = delay_line(8, 0)
  assert_true(delay.tick(0.5) == 0.5)
  assert_true(delay.tick(0.7) == 0.7)
  delay.set_delay_samples(@dsp.DelaySamples(1, capacity=8))
  assert_eq(delay.tick(0.0), Float::from_double(0.7).to_double())
}

///|
test "delay history overflows without clipping and reset discards nonfinite echoes" {
  let delay = delay_line(1, 1)
  assert_eq(delay.tick(1.0e40), 0.0)
  assert_eq(delay.tick(0.0), @double.infinity)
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
  delay.set_delay_samples(@dsp.DelaySamples(1, capacity=8))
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
  delay.set_delay_samples(@dsp.DelaySamples(4, capacity=8))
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
  Tick(Double)
  Reset
  SetDelay(Int32)
}

///|
struct PhysicalDelayReference {
  mut history : Array[Double]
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
  input : Double,
) -> Double {
  if reference.delay_samples == 0 {
    reference.history.push(Float::from_double(input).to_double())
    input
  } else {
    let history_length = reference.history.length()
    let output = if history_length >= reference.delay_samples {
      reference.history[history_length - reference.delay_samples]
    } else {
      0.0
    }
    reference.history.push(
      Float::from_double(input + output * reference.feedback).to_double(),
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
        assert_true((actual_output - reference_output).abs() < 0.000000000001)
      }
      Reset => {
        actual.reset()
        physical_reference_reset(reference)
      }
      SetDelay(delay_samples) => {
        actual.set_delay_samples(
          @dsp.DelaySamples(delay_samples, capacity=actual.max_delay_samples()),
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
