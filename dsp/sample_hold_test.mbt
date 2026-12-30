///|
fn hold() -> @dsp.SampleHold {
  @dsp.SampleHold(try! @dsp.SampleRate(1000.0))
}

///|
test "a value is held, and changes between samples" {
  // 400 a second at 1000 Hz: moments at 0, 2.5, 5 and 7.5 samples.
  let hold = hold()
  let got = [
    for i in 0..<9 => hold.tick(Float::from_int(i), rate=400.0).to_double()
  ]
  // In the sample up to 3, half is 0 and half is 2.5.
  let expected = [0.0, 0.0, 0.0, 1.25, 2.5, 2.5, 5.0, 5.0, 6.25]
  for i, value in got {
    is_near(value, expected[i], within=1.0e-4)
  }
}

///|
test "the first sample is taken at once, also after a reset" {
  let hold = hold()
  let play = () => {
    [
      hold.tick(0.7, rate=10.0),
      hold.tick(0.1, rate=10.0),
      hold.tick(0.2, rate=10.0),
    ]
  }
  let first = play()
  assert_eq(first, [0.7, 0.7, 0.7])
  hold.reset()
  assert_eq(play(), first)
}

///|
test "a rate keeps its time for minutes" {
  // A third of a second does not end at a sample. 901 of them end in 300.5 seconds.
  let hold = hold()
  let mut changes = 0
  let mut before : Float = 0.0
  let mut was_moving = false
  for i in 0..<300500 {
    let value = hold.tick(Float::from_int(i), rate=3.0)
    let is_moving = value != before
    if is_moving && !was_moving {
      changes += 1
    }
    was_moving = is_moving
    before = value
  }
  assert_eq(changes, 901)
}

///|
test "any rate gives a number that is no louder than what came in" {
  let samples = any_samples()
  for
    rate in [
      (0.0 : Float),
      -5.0,
      0.1,
      37.0,
      999.0,
      1000.0,
      1.0e30,
      @float.not_a_number,
      @float.infinity,
    ] {
    let hold = hold()
    let mut most = 0.0
    for sample in samples {
      if !sample.is_nan() {
        most = most.max(sample.abs().to_double())
      }
      let out = hold.tick(sample, rate~).to_double()
      guard out.abs() <= most else { fail("\{rate}: \{sample} gives \{out}") }
    }
  }
}

///|
test "the lowest rate still ends what it holds" {
  let hold = hold()
  ignore(hold.tick(1.0, rate=0.0))
  let mut out : Float = 1.0
  // 10 seconds.
  for _ in 0..<10002 {
    out = hold.tick(0.0, rate=0.0)
  }
  assert_eq(out, 0.0)
}
