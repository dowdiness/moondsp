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
      it("sine(pitch).crush()"),
      it("sine(pitch).rate()"),
    ]
    .map(mistake)
    .join("\n"),
    content=(
      #|'warm' needs 'amount' | warm(); }
      #|'fold' takes no more than 1 values | 2); }
      #|'warm' works on a sound, which is written before it: x.warm(amount) | warm(sine(pi
      #|'crush' needs 'bits' | crush(); }
      #|'rate' needs 'hertz' | rate(); }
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
      "saw(pitch).warm(1 + 5 * decay(0.05)) + sine(pitch).fold(3 + 2 * sine(7)) + sine(pitch).crush(3.5 + sine(5)).rate(6000 + 3000 * sine(3)) + 0.3 * self.ago(0.01).warm(2)",
    ),
  )
  let mut hash = 17U
  for sample in samples {
    hash = (hash * 16777619) ^ sample.reinterpret_as_uint()
  }
  inspect(hash, content="1873878878")
}

///|
test "crush and rate make steps in level and in time" {
  let time = (p : @moondsp.PatchBuilder[@moondsp.PatchControl]) => {
    p.decay(gate=p.gate(Gate), time=0.05)
  }
  plays_like(it("sine(pitch).crush(3) * decay(0.05)"), p => {
    p.sine(pitch(p)).crush(3.0) * time(p)
  })
  plays_like(it("sine(pitch).rate(2000 + 1000 * sine(7)) * decay(0.05)"), p => {
    p.sine(pitch(p)).rate(p.constant(2000.0) + p.sine(7.0).gain(1000.0)) *
    time(p)
  })
  // The note ends with its shape.
  plays_like(it("(sine(pitch) * decay(0.05)).rate(6000).crush(4)"), p => {
    (p.sine(pitch(p)) * time(p)).rate(6000.0).crush(4.0)
  })
  // A number by chance, eight times a second.
  plays_like(it("sine(300 + 200 * noise().rate(8)) * decay(0.3)"), p => {
    p.sine(p.constant(300.0) + p.noise(seed=1).rate(8.0).gain(200.0)) *
    p.decay(gate=p.gate(Gate), time=0.3)
  })
}

///|
test "24 written bits leave the sound as it was, to the last bit" {
  let plain = note_of(it("saw(pitch) * decay(0.1)"))
  assert_eq(note_of(it("saw(pitch).crush(24) * decay(0.1)")), plain)
  assert_true(note_of(it("saw(pitch).crush(12) * decay(0.1)")) != plain)
}

///|
/// A held wave goes no farther than the wave, and a crushed one half a step
/// farther: 0.05 + 0.02 * 1.3.
test "steps say how far a time with them can go" {
  plays_like(it("noise().ago(0.05 + 0.05 * sine(20).rate(90)) * decay(0.3)"), p => {
    let time = p.sine(20.0).rate(90.0).gain(0.05) + p.constant(0.05)
    p.noise(seed=1).ago(time, longest_s=0.1) *
    p.decay(gate=p.gate(Gate), time=0.3)
  })
  plays_like(
    it("noise().ago(0.05 + 0.02 * (0.8 * sine(20)).crush(1)) * decay(0.3)"),
    p => {
      let time = p.sine(20.0).gain(0.8).crush(1.0).gain(0.02) + p.constant(0.05)
      p.noise(seed=1).ago(time, longest_s=0.076) *
      p.decay(gate=p.gate(Gate), time=0.3)
    },
  )
}
