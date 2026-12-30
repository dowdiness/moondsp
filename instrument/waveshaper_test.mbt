///|
/// The first 4800 samples of a note of `it`, an A of 220 Hz.
fn note_of(text : String) -> Array[Float] raise {
  let runtime = @moondsp.PatchRuntime(
    @instrument.read_instruments(text)["it"].patch(),
    @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(48000.0),
      block_size=480,
    ),
  )
  ignore(runtime.set(Note, 57.0))
  ignore(runtime.set_gate(Gate, true))
  let samples = []
  for _ in 0..<10 {
    ignore(runtime.process())
    for sample in runtime.output().left {
      samples.push(sample)
    }
  }
  samples
}

///|
test "warm and fold bend what stands before the dot" {
  let time = (p : @moondsp.PatchBuilder[@moondsp.PatchControl]) => {
    p.decay(gate=p.gate(Gate), time=0.05)
  }
  plays_like(it("sine(pitch).warm(2) * decay(0.05)"), p => {
    p.sine(pitch(p)).warm(2.0) * time(p)
  })
  // An amount that moves.
  plays_like(it("sine(pitch).fold(3 + 2 * sine(7)) * decay(0.05)"), p => {
    p.sine(pitch(p)).fold(p.constant(3.0) + p.sine(7.0).gain(2.0)) * time(p)
  })
  // What is over stays silent, so the note ends with its shape.
  plays_like(it("(sine(pitch) * decay(0.05)).fold(3).warm(2)"), p => {
    (p.sine(pitch(p)) * time(p)).fold(3.0).warm(2.0)
  })
}

///|
test "a written amount of 0 or less leaves the sound as it was, to the last bit" {
  let plain = note_of(it("saw(pitch) * decay(0.1)"))
  for bent in ["warm(0)", "fold(0)", "warm(-3)", "fold(1 - 1)"] {
    assert_eq(note_of(it("saw(pitch).\{bent} * decay(0.1)")), plain)
  }
  assert_true(note_of(it("saw(pitch).warm(0.5) * decay(0.1)")) != plain)
}

///|
test "a score sets an amount, as any input" {
  let sound = amount => {
    "sound it(pitch, drive = \{amount}) { output 0.3 * sine(pitch).fold(drive) * decay(0.05); } bpm(240); "
  }
  assert_eq(
    render(sound("1") + "s(\"it\").drive(4)"),
    render(sound("4") + "s(\"it\")"),
  )
  assert_true(
    render(sound("1") + "s(\"it\")") != render(sound("4") + "s(\"it\")"),
  )
}

///|
test "a mistake about an amount is told at its place" {
  inspect(
    [
      it("sine(pitch).warm()"),
      it("sine(pitch).fold(1, 2)"),
      it("warm(sine(pitch), 2)"),
    ]
    .map(mistake)
    .join("\n"),
    content=(
      #|'warm' needs 'amount' | warm(); }
      #|'fold' takes no more than 1 values | 2); }
      #|'warm' works on a sound, which is written before it: x.warm(amount) | warm(sine(pi
    ),
  )
}

///|
/// 0.1 * sine, bent by 10, is between -1 and 1. So the longest time is 0.1 seconds.
test "a bent wave says how far a time with it can go" {
  plays_like(
    it("noise().ago(0.05 + 0.05 * (0.1 * sine(20)).warm(10)) * decay(0.3)"),
    p => {
      let time = p.sine(20.0).gain(0.1).warm(10.0).gain(0.05) + p.constant(0.05)
      p.noise(seed=1).ago(time, longest_s=0.1) *
      p.decay(gate=p.gate(Gate), time=0.3)
    },
  )
}

///|
/// What is quiet comes back louder, by 0.8 * sqrt(1 + 2²) = 1.79, until the curve holds it.
test "a loop that a bend makes louder goes on at one level" {
  let samples = note_of(
    it("0.1 * sine(pitch) * decay(0.01) + 0.8 * self.ago(0.005).warm(2)"),
  )
  for sample in samples {
    assert_true(sample.abs() < 1.5)
  }
  let last = samples[4000:]
    .iter()
    .fold(init=(0.0 : Float), (x, y) => x.max(y.abs()))
  assert_true(last > 0.3, msg="\{last}")
}

///|
/// The hash is that of the first run on native. CI runs this on every target.
test "a bent sound is the same on every target" {
  let samples = note_of(
    it(
      "saw(pitch).warm(1 + 5 * decay(0.05)) + sine(pitch).fold(3 + 2 * sine(7)) + 0.3 * self.ago(0.01).warm(2)",
    ),
  )
  let mut hash = 17U
  for sample in samples {
    hash = (hash * 16777619) ^ sample.reinterpret_as_uint()
  }
  inspect(hash, content="3806471592")
}
