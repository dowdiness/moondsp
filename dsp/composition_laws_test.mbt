// #394. An operation controls the left instance only. Reset clears its
// memory immediately, even while frozen, and leaves the mode alone.

///|
#derive(Debug)
priv enum BranchMode {
  Play
  Mute
  Freeze
}

///|
#derive(Debug)
priv enum BranchOp {
  Set(BranchMode)
  Reset
}

///|
#valtype
priv struct EchoStep {
  next : Float
  output : Float
}

///|
/// One initialized cell. Keep the read separate from the decision to write.
fn echo_step(
  history : Float,
  x : Float,
  feedback : Double,
  mode : BranchMode,
) -> EchoStep {
  let output = if mode is Play { history } else { 0.0F }
  if mode is Freeze {
    return { next: history, output, }
  }
  // DelayLine flushes the unrounded Double sum before one Float write.
  let sum = x.to_double() + history.to_double() * feedback
  let next = if sum.abs() < 1.0e-30 { 0.0F } else { Float::from_double(sum) }
  { next, output, }
}

///|
/// Match absolute frames independently of the block cursor.
fn echo_trace(
  input : FixedArray[Float],
  feedback~ : Double = 0.5,
  ops~ : Array[(Int32, BranchOp)] = [],
) -> FixedArray[Float] {
  let output = FixedArray::make(input.length(), @float.not_a_number)
  let mut history = 0.0F
  let mut mode = Play
  for n, x in input {
    for (at, op) in ops {
      if at == n {
        match op {
          Set(next) => mode = next
          Reset => history = 0.0F
        }
      }
    }
    let step = echo_step(history, x, feedback, mode)
    output[n] = step.output
    history = step.next
  }
  output
}

///|
/// All 4³ prefixes, followed by two reads of any pending history and
/// another excitation. The suffix is part of every comparison.
fn composition_inputs() -> Array[FixedArray[Float]] {
  let xs : FixedArray[Float] = [0.0, 1.0, -1.0, 0.1]
  Array::makei(64, k => {
    [xs[k % 4], xs[k / 4 % 4], xs[k / 16], 0.0, 0.0, -0.5, 0.0]
  })
}

///|
/// A pure Float function is already a sample stage. A stateful stage
/// closes over exactly one ready-to-use line constructed here.
fn echo_stage(feedback : Double) -> ((Float) -> Float) raise {
  let line = delay_line(1, 1, feedback~)
  x => line.tick(x)
}

///|
fn in_series(f : (Float) -> Float, g : (Float) -> Float) -> (Float) -> Float {
  x => g(f(x))
}

///|
test "identity and serial regrouping preserve two histories around a nonlinear stage" {
  let id = (x : Float) => x
  let square = (x : Float) => x * x
  for input in composition_inputs() {
    let single = echo_trace(input)
    let both = echo_trace(single.map(x => x * x), feedback=-0.25)
    // Construct every occurrence separately. Only the parentheses move.
    let left = in_series(in_series(echo_stage(0.5), square), echo_stage(-0.25))
    let right = in_series(echo_stage(0.5), in_series(square, echo_stage(-0.25)))
    for
      (name, stage, expected) in [
        ("plain", echo_stage(0.5), single),
        ("id >>> f", in_series(id, echo_stage(0.5)), single),
        ("f >>> id", in_series(echo_stage(0.5), id), single),
        ("(f >>> g) >>> h", left, both),
        ("f >>> (g >>> h)", right, both),
      ] {
      let actual = input.map(stage)
      check_clock_audio(
        expected[:],
        actual[:],
        "\{name} input \{repr(input)} no operations, single frames",
      )
    }
  }
}

///|
test "reset after a generated prefix sounds like fresh construction on the same continuation" {
  let continuation : FixedArray[Float] = [0.0, 1.0, -0.25, 0.0, 0.0]
  let expected = echo_trace(continuation)
  for prefix in composition_inputs() {
    let line = delay_line(1, 1, feedback=0.5)
    for x in prefix[:3] {
      ignore(line.tick(x))
    }
    line.reset()
    let fresh = delay_line(1, 1, feedback=0.5)
    for (name, instance) in [("fresh", fresh), ("reset", line)] {
      let actual = continuation.map(x => instance.tick(x))
      check_clock_audio(
        expected[:],
        actual[:],
        "\{name} after \{repr(prefix[:3])}, continuation \{repr(continuation)}, single frames",
      )
    }
  }
}

///|
test "retrigger keeps the current envelope level while reset restarts from silence" {
  let env = envelope(4, 0, 0.5, 4)
  env.gate_on()
  for _ in 0..<4 {
    ignore(env.tick())
  }
  let sustain = env.tick()
  env.gate_on()
  let restrike = env.tick()
  env.reset()
  let idle = env.tick()
  env.gate_on()
  check_clock_audio(
    [0.5, 0.75, 0.0, 0.25],
    [sustain, restrike, idle, env.tick()],
    "ADSR from sustain, gate on, reset, gate on (frames relative to sustain)",
  )
}

///|
test "only the one-sample path breaks the dependence on the current input" {
  // Vary only the present input. Both paths remember it on the next frame.
  for x in [1.0F, -1.0F] {
    let direct = delay_line(1, 0)
    let delayed = delay_line(1, 1)
    let now = direct.tick(x)
    let old = delayed.tick(x)
    direct.set_delay_samples(@dsp.DelaySamples(samples=1, capacity=1))
    check_clock_audio(
      [x, x],
      [now, direct.tick(0.0)],
      "input [\{x},0] delay 0 then 1",
    )
    check_clock_audio(
      [0.0, x],
      [old, delayed.tick(0.0)],
      "input [\{x},0] delay 1",
    )
  }
}
