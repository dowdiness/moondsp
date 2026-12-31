///|
test "self is what the sound gives, and ago when it was" {
  let time = (p : @moondsp.PatchBuilder[@moondsp.PatchControl]) => {
    p.shape(gate=p.gate(Gate), decay=0.05)
  }
  plays_like(it("sine(pitch) * decay(0.05) + 0.6 * self.ago(0.1).lpf(1500)"), p => {
    let struck = p.sine(pitch(p)) * time(p)
    p.feedback(past => {
      struck + past.ago(0.1, longest_s=0.1).lowpass(cutoff_hz=1500.0).gain(0.6)
    })
  })
  // Of what is not itself. There it is one place in the past and no loop.
  plays_like(it("(sine(pitch) * decay(0.05)).ago(0.1)"), p => {
    (p.sine(pitch(p)) * time(p)).ago(0.1, longest_s=0.1)
  })
  // A time that moves.
  plays_like(it("saw(pitch).ago(0.01 + 0.004 * sine(3)) * decay(0.05)"), p => {
    p
    .saw(pitch(p))
    .ago(p.constant(0.01) + p.sine(3.0).gain(0.004), longest_s=0.014) *
    time(p)
  })
}

///|
test "each sound has its own self, wherever it is used" {
  let echo = "sound echo(signal, time) { output signal + 0.5 * self.ago(time); } "
  let struck = "sine(pitch) * decay(0.05)"
  plays_like(
    echo + it("(\{struck}).echo(0.1).echo(0.03) + 0.3 * self.ago(0.07)"),
    p => {
      let struck = p.sine(pitch(p)) * p.shape(gate=p.gate(Gate), decay=0.05)
      p.feedback(outer => {
        let first = p.feedback(past => {
          struck + past.ago(0.1, longest_s=0.1).gain(0.5)
        })
        let second = p.feedback(past => {
          first + past.ago(0.03, longest_s=0.03).gain(0.5)
        })
        second + outer.ago(0.07, longest_s=0.07).gain(0.3)
      })
    },
  )
  // What stands in the brackets of another sound still is about this one.
  plays_like(echo + it("(\{struck} + 0.4 * self.ago(0.05)).echo(0.1)"), p => {
    let struck = p.sine(pitch(p)) * p.shape(gate=p.gate(Gate), decay=0.05)
    p.feedback(past => {
      struck +
      past.ago(0.05, longest_s=0.05).gain(0.4) +
      past.ago(0.1, longest_s=0.1).gain(0.5)
    })
  })
  // In a `let`, also one that is not heard.
  plays_like(
    "sound it(pitch) { let late = 0.5 * self.ago(0.1); let idle = self.ago(1); output \{struck} + late; }",
    p => {
      let struck = p.sine(pitch(p)) * p.shape(gate=p.gate(Gate), decay=0.05)
      p.feedback(past => struck + past.ago(0.1, longest_s=0.1).gain(0.5))
    },
  )
}

///|
test "a mistake about the past is told at its place" {
  let written = [
    it("self"),
    it("self * decay(1)"),
    it("self.lpf(100).ago(1)"),
    it("self(1)"),
    it("sine(pitch).ago()"),
    it("sine(pitch).ago(1, 2)"),
    it("sine(pitch).ago(-1)"),
    it("sine(pitch).ago(3 + noise().lpf(100))"),
    "sound it(pitch, time = 0.1) { output sine(pitch).ago(2 * time); }",
    it("sine(pitch).ago(min(3 + noise().lpf(100), 3.5))"),
    it("ago(sine(pitch), 1)"),
    "sound self(pitch) { output pitch; }",
    "sound it(ago = 1) { output ago; }",
    "sound it(pitch) { let self = 1; output pitch; }",
    "sound it(late = decay(self.ago(1))) { output late; }",
    it("sine(pitch) * decay(1) + self.ago(40)"),
  ]
  inspect(
    written.map(mistake).join("\n"),
    content=(
      #|say when: self.ago(seconds) | self; }
      #|say when: self.ago(seconds) | self * decay
      #|say when: self.ago(seconds) | self.lpf(100
      #|say when: self.ago(seconds) | self(1); }
      #|'ago' needs 'time' | ago(); }
      #|'ago' takes no more than 1 values | 2); }
      #|a time ago is 0 seconds or more, not -1 | -1); }
      #|nothing says how long this time can get; limit it, as in min(x, 0.5) | 3 + noise().
      #|nothing says how long this time can get; limit it, as in min(x, 0.5) | 2 * time); }
      #|accepted
      #|expected a value, found 'ago' | ago(sine(pit
      #|'self' is a word of the notation; choose another name | self(pitch) 
      #|'ago' is a word of the notation; choose another name | ago = 1) { o
      #|'self' is a word of the notation; choose another name | self = 1; ou
      #|'self' is what a sound gives; it has none here | self.ago(1))
      #|with 'it', the times ago of the text add up to more than 348 seconds; those of a note count once for each of its voices, and those of a sound after a phrase twice, for two ears, with 4 seconds for a .delay before it and 0.6 for a .room | it(pitch) { 
    ),
  )
}

///|
test "a score sets a time, as any input" {
  let sound = "sound it(pitch, time = 0.05) { output 0.3 * sine(pitch) * decay(0.05) + 0.5 * self.ago(time); } bpm(240); "
  let own = "sound it(pitch, time = 0.02) { output 0.3 * sine(pitch) * decay(0.05) + 0.5 * self.ago(time); } bpm(240); "
  assert_eq(render(sound + "s(\"it\").time(0.02)"), render(own + "s(\"it\")"))
  assert_true(render(sound + "s(\"it\")") != render(own + "s(\"it\")"))
  inspect(
    [
      refusal(sound + "s(\"it\").time(3)"),
      refusal(sound + "s(\"it\").time(-0.1)"),
    ].join("\n"),
    content=(
      #|position 114: control 'time' on instrument 'it' expects a value between 0 and 2, got 3
      #|position 114: control 'time' on instrument 'it' expects a value between 0 and 2, got -0.1
    ),
  )
}

///|
/// How loud a note is from 0.5 to 1 s after its start.
fn rings_at(text : String) -> Double raise {
  let patch = @instrument.read_instruments(text)["it"]
  let runtime = @moondsp.PatchRuntime(
    patch.patch(),
    @moondsp.DspContext(sample_rate=@moondsp.SampleRate(8000.0), block_size=400),
  )
  ignore(runtime.set(Note, 57.0))
  ignore(runtime.set_gate(Gate, true))
  let mut sum = 0.0
  for block in 0..<20 {
    ignore(runtime.process())
    if block >= 10 {
      for y in runtime.output().left {
        sum += y.to_double() * y.to_double()
      }
    }
  }
  sum.sqrt()
}

///|
test "a loop is only turned down if it could get louder and louder" {
  let parts =
    #|sound echo(signal, time, level) { output signal + level * self.ago(time); }
    #|sound ring(signal) { output signal.echo(0.1, 0.5); }
  let parts = parts + "\n"
  let is_turned_down = loop_ => {
    // What is a thousand times as loud then is not a thousand times as loud.
    let at = level => {
      rings_at(
        parts +
        "sound it(pitch, more = 0.5) { output \{level} * sine(pitch) * decay(0.2) + \{loop_}; }",
      )
    }
    (at("4") / at("0.004") / 1000.0 - 1.0).abs() > 0.001
  }
  for
    weaker in [
      "0.6 * self.ago(0.1)", "0.9 * self.ago(0.05).lpf(1500)", "self.ago(0.1).hpf(100).gain(-0.9)",
      "0.5 * self.ago(0.1) + 0.4 * self.ago(0.03)", "self.ago(0.1) * (0.5 + 0.4 * sine(2))",
      "self.ago(0.1 + 0.01 * sine(2)) * 0.8", "0.3 * self.ago(0.1).lpf(900, 2)",
      "0.4 * self.ago(0.05).echo(0.1, 0.5)", "self.ago(0.1) * decay(5) * 0.9", "0.9 * self.ago(0.05).bpf(900, 5)",
    ] {
    if is_turned_down(weaker) {
      fail(weaker)
    }
  }
  for
    louder in [
      "1.1 * self.ago(0.1)", "self.ago(0.1)", "0.6 * self.ago(0.1) + 0.5 * self.ago(0.1)",
      "self.ago(0.1) * (0.8 + 0.4 * sine(2))", "0.7 * self.ago(0.1).lpf(440, 2)",
      "0.6 * self.ago(0.05).echo(0.1, 0.5)", "more * self.ago(0.1)", "self.ago(0.1) * self.ago(0.05)",
      "0.9 * self.ago(0.1).echo(0.1, 1.1)", "0.9 * self.ago(0.05).lpf(900 + 500 * sine(3))",
      "0.9 * self.ago(0.05 + 0.01 * sine(2)).lpf(900)",
    ] {
    if !is_turned_down(louder) {
      fail(louder)
    }
  }
}

///|
/// A filter keeps more than it gives, and gives it when its cutoff falls. So the loop
/// gets louder though every number in it is below 1.
test "a loop with a filter that moves does not grow without end" {
  let patch = @instrument.read_instruments(
      "sound it(pitch) { output 0.001 * sine(19200) + 0.9 * (self.ago(0.0019791667) * sine(19200)).lpf(11760 + 12000 * square(252.6316)); }",
    )["it"]
  let runtime = @moondsp.PatchRuntime(
    patch.patch(),
    @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(48000.0),
      block_size=480,
    ),
  )
  ignore(runtime.set_gate(Gate, true))
  let mut loudest : Float = 0.0
  for _ in 0..<100 {
    ignore(runtime.process())
    for y in runtime.output().left {
      loudest = loudest.max(y.abs())
    }
  }
  // Twice full scale, through the filter once more.
  assert_true(loudest < 20.0, msg="\{loudest}")
}
