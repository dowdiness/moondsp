///|
fn struck(
  p : @moondsp.PatchBuilder[@moondsp.PatchControl],
) -> @moondsp.Signal[@moondsp.PatchControl] {
  p.sine(pitch(p)) * p.shape(gate=p.gate(Gate), decay=0.05)
}

///|
test "a sound divides by what moves, and takes the larger or the smaller of two" {
  let struck_text = "sine(pitch) * decay(0.05)"
  // From 1 to 3.
  plays_like(it("\{struck_text} / (2 + sine(3))"), p => {
    struck(p) / (p.constant(2.0) + p.sine(3.0))
  })
  // Below 0.
  plays_like(it("\{struck_text} / (sine(3) - 2)"), p => {
    struck(p) / (p.sine(3.0) + p.constant(-2.0))
  })
  // Of a number too.
  plays_like(it("sine(pitch) * decay(0.05) * (1 / (2 + sine(3)))"), p => {
    struck(p) * (p.constant(1.0) / (p.constant(2.0) + p.sine(3.0)))
  })
  plays_like(it("min(max(3 * (\{struck_text}), -1), 1)"), p => {
    struck(p).gain(3.0).max(p.constant(-1.0)).min(p.constant(1.0))
  })
  // Divided by its own loudness.
  plays_like(
    "sound even(signal) { output signal / max(max(signal, -signal).lpf(10), 0.25); } " +
    it("(\{struck_text}).even()"),
    p => {
      let x = struck(p)
      x / x.max(-x).lowpass(cutoff_hz=10.0, q=0.707).max(p.constant(0.25))
    },
  )
}

///|
/// How loud a note is from 0.1 to 0.2 s after its end, which comes at once.
fn after_its_end(output : String) -> Float raise {
  let runtime = @moondsp.PatchRuntime(
    @instrument.read_instruments(it(output))["it"].patch(),
    @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(48000.0),
      block_size=480,
    ),
  )
  ignore(runtime.set(Note, 57.0))
  ignore(runtime.set_gate(Gate, true))
  ignore(runtime.process())
  ignore(runtime.set_gate(Gate, false))
  let mut loudest : Float = 0.0
  for block in 0..<20 {
    ignore(runtime.process())
    if block >= 10 {
      for sample in runtime.output().left {
        loudest = loudest.max(sample.abs())
      }
    }
  }
  loudest
}

///|
test "what ends by itself rings on after its note, and what does not is cut" {
  let struck = "(sine(pitch) * decay(1))"
  for
    output in [
      struck,
      "\{struck} / (2 + sine(3))",
      "min(max(\{struck}, -1), 1)",
      "max(\{struck}, 0.2) - 0.2",
      "max(\{struck}, -0.5 * \{struck})",
    ] {
    assert_true(after_its_end(output) > 0.03, msg=output)
  }
  for
    output in [
      "sine(pitch) / (2 + sine(3))",
      "max(\{struck}, 0.2)",
      "max(\{struck}, sine(3))",
    ] {
    assert_true(after_its_end(output) < 0.0001, msg=output)
  }
}

///|
test "two numbers are one number" {
  assert_eq(
    note_of(it("sine(pitch) * decay(0.05) * max(0.2, 0.5) / min(3, 2)")),
    note_of(it("sine(pitch) * decay(0.05) * 0.5 / 2")),
  )
  // As one is asked for.
  assert_eq(
    note_of(it("sine(pitch) * decay(max(0.01, 0.05))")),
    note_of(it("sine(pitch) * decay(0.05)")),
  )
}

///|
test "a divisor that can come to 0 is refused at its place" {
  let written = [
    "decay(2)", "sine(2)", "(1 + sine(2))", "(1.0009 + sine(2))", "sine(pitch).lpf(10)",
    "max(sine(2), 0)", "min(sine(2), 0.5)", "pitch", "max(pitch, sine(3))", "(2 + sine(1)).ago(0.1)",
    "(2 + sine(1)).warm(1)",
  ]
  for divisor in written {
    inspect(
      mistake(it("1 / \{divisor}")).split(" | ").to_array()[0],
      content="this can come to 0, and nothing can be divided by that; keep it away from 0, as in max(x, 0.01)",
    )
  }
  inspect(
    [
      it("1 / decay(2)"),
      "sound it(width = 2) { output decay(1) / width; }",
      it("max(sine(1))"),
      it("max(1, 2, 3)"),
      it("sine(pitch).max(1)"),
    ]
    .map(mistake)
    .join("\n"),
    content=(
      #|this can come to 0, and nothing can be divided by that; keep it away from 0, as in max(x, 0.01) | decay(2); }
      #|this can come to 0, and nothing can be divided by that; keep it away from 0, as in max(x, 0.01) | 2) { output 
      #|'max' needs 'b' | max(sine(1))
      #|'max' takes no more than 2 values | 3); }
      #|'max' does not work on a sound: it has no 'signal'; write max(a, b) | max(1); }
    ),
  )
  let allowed = [
    "(1.002 + sine(2))", "(2 + sine(2)).rate(8)", "max(pitch, 20)", "min(sine(2), -0.5)",
    "max(2 + sine(1), sine(3))", "max((2 + sine(1)).ago(0.1), 0.5)",
  ]
  for divisor in allowed {
    ignore(note_of(it("decay(0.1) / \{divisor}")))
  }
}

///|
/// A limit on a pitch is one on the time of a string: 1 / 20 of a second and not 2.
test "a string is as long as the lowest pitch that it is given" {
  plays_like(it("noise() * decay(0.01) + 0.9 * self.ago(1 / max(pitch, 20))"), p => {
    let hit = p.noise(seed=1) * p.shape(gate=p.gate(Gate), decay=0.01)
    let time = p.constant(1.0) / pitch(p).max(p.constant(20.0))
    p.feedback(past => hit + past.ago(time, longest_s=0.05).gain(0.9))
  })
}

///|
test "after a phrase the brackets say whether a divisor can come to 0" {
  let play = values => {
    "sound over(signal, by) { output signal / by; } note(\"a3\").s(\"marimba\").over(\{values})"
  }
  for values in ["2", "\"2 0.5\"", "sine.range(0.2, 3)", "\"-1 -2\""] {
    ignore(render(play(values)))
  }
  inspect(
    ["0", "\"2 0\"", "sine.range(-1, 1)", "\"1 -1\""]
    .map(values => refusal(play(values)))
    .join("\n"),
    content=(
      #|position 76: in 'over': nothing can be divided by 0
      #|position 76: in 'over': this can come to 0, and nothing can be divided by that; keep it away from 0, as in max(x, 0.01)
      #|position 76: in 'over': this can come to 0, and nothing can be divided by that; keep it away from 0, as in max(x, 0.01)
      #|position 76: in 'over': this can come to 0, and nothing can be divided by that; keep it away from 0, as in max(x, 0.01)
    ),
  )
}

///|
/// The hash is that of the first run on native. CI runs this on every target.
test "a calculated sound is the same on every target" {
  let samples = note_of(
    it(
      "saw(pitch) / (2 + sine(3)) + min(max(1000 * (saw(pitch) - 0.2), -1), 1) * decay(0.05) + 0.5 * self.ago(1 / max(pitch, 20))",
    ),
  )
  let mut hash = 17U
  for sample in samples {
    hash = (hash * 16777619) ^ sample.reinterpret_as_uint()
  }
  inspect(
    hash,
    content=(
      #|757525588
    ),
  )
}
