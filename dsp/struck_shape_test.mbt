///|
/// A shape with only a decay, of so many samples.
fn struck(samples : Int32) -> @dsp.Shape raise {
  let sample_rate = @dsp.SampleRate(48000.0)
  @dsp.Shape(
    attack=@dsp.StageTime::seconds(0.0, sample_rate),
    hold=fall_time(4147200000.0),
    decay=fall_time(samples.to_double()),
    sustain=@dsp.SustainLevel(0.0),
    release=fall_time(4147200000.0),
    ends_with_note=false,
    sample_rate~,
  )
}

///|
/// So many samples. A day of them is for ever.
fn fall_time(samples : Double) -> @dsp.ShapeTime raise {
  let rate = @dsp.SampleRate(48000.0)
  @dsp.ShapeTime::assume_valid_seconds(samples / rate.hz, rate)
}

///|
test "a decay is silent until it starts, falls 60 dB in its time, then is idle" {
  let decay = struck(480)
  assert_true(decay.is_idle())
  assert_eq(decay.tick(), 0.0)
  decay.gate_on()
  assert_eq(decay.tick(), 1.0)
  let mut last : Float = 1.0
  for n in 1..<480 {
    let level = decay.tick()
    assert_true(level < last && level > 0.0)
    if n == 240 {
      // Half the time is half the fall in dB.
      assert_true((level.to_double() - 0.0316228).abs() < 1.0e-5)
    }
    last = level
  }
  assert_true((last.to_double() - 0.0010145).abs() < 1.0e-6)
  assert_true(decay.is_idle())
  assert_eq(decay.tick(), 0.0)
}

///|
test "a decay of no time is one sample long, and starts again from 1" {
  let decay = struck(0)
  decay.gate_on()
  assert_eq([decay.tick(), decay.tick()], [1.0, 0.0])
  let long = struck(100)
  long.gate_on()
  for _ in 0..<50 {
    ignore(long.tick())
  }
  long.gate_on()
  assert_eq(long.tick(), 1.0)
  long.reset()
  assert_true(long.is_idle())
}

///|
test "a decay ends in its time, short or long" {
  for samples in [1, 2, 3, 100, 4799, 48000, 1000003, 28800000] {
    let decay = struck(samples)
    decay.gate_on()
    for _ in 0..<(samples - 1) {
      ignore(decay.tick())
    }
    assert_true(!decay.is_idle(), msg="\{samples} ended early")
    ignore(decay.tick())
    assert_true(decay.is_idle(), msg="\{samples} ended late")
  }
}

///|
test "the longest decays still fall" {
  let decay = struck(2147483647)
  decay.gate_on()
  for _ in 0..<100000 {
    ignore(decay.tick())
  }
  // 100,000 of 2,147,483,647 samples of 60 dB.
  let fall = 1.0 - decay.tick().to_double()
  assert_true((fall - 3.2166e-4).abs() < 1.0e-6, msg="\{fall}")
}

///|
test "a new time goes on from the present level at the new pace" {
  let decay = struck(1000)
  decay.gate_on()
  for _ in 0..<500 {
    ignore(decay.tick())
  }
  // Half the fall is left, and takes half of the new time.
  decay.set_decay(fall_time(4000.0))
  for _ in 0..<1000 {
    ignore(decay.tick())
  }
  let level = decay.tick().to_double()
  assert_true((level - @math.pow(0.001, 0.75)).abs() < 1.0e-6, msg="\{level}")
  for _ in 1001..<1999 {
    ignore(decay.tick())
  }
  assert_true(!decay.is_idle())
  decay.set_decay(fall_time(0.0))
  ignore(decay.tick())
  assert_true(decay.is_idle())
}
