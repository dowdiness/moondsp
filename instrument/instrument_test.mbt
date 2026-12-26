///|
/// The voice of the only instrument written as `output ...;` against a patch
/// made by hand: the same note, held for 200 ms of 1 s, sample by sample.
fn plays_like(
  written : String,
  by_hand : (@moondsp.PatchBuilder[@moondsp.PatchControl]) -> @moondsp.Signal[
    @moondsp.PatchControl,
  ],
) -> Unit raise {
  let run = (patch : @player.VoicePatch) => {
    let runtime = @moondsp.PatchRuntime(
      patch.patch(),
      @moondsp.DspContext(
        sample_rate=@moondsp.SampleRate(48000.0),
        block_size=480,
      ),
    )
    ignore(runtime.set(Note, 57.0))
    ignore(runtime.set_gate(Gate, true))
    let heard = []
    for block in 0..<100 {
      if block == 20 {
        ignore(runtime.set_gate(Gate, false))
      }
      ignore(runtime.process())
      for y in runtime.output().left() {
        heard.push(y)
      }
    }
    heard
  }
  let expected = run(
    @player.VoicePatch::build(voices=12, p => {
      @player.score_filters(p, by_hand(p))
    }),
  )
  assert_true(expected.iter().any(y => y.abs() > 0.01), msg=written)
  let sounds = @instrument.read(written, @sounds.standard()).sounds
  let sound = sounds.catalog().find("it").unwrap()
  // A five-note chord in both ears takes ten.
  assert_eq(sounds.instrument(sound).voices(), 12)
  let got = run(sounds.instrument(sound))
  for i, y in got {
    guard y == expected[i] else {
      fail("\{written}: sample \{i} is \{y}, not \{expected[i]}")
    }
  }
}

///|
fn it(output : String) -> String {
  "instrument it { output \{output}; }"
}

///|
fn pitch(
  p : @moondsp.PatchBuilder[@moondsp.PatchControl],
) -> @moondsp.Signal[@moondsp.PatchControl] {
  p.param(Note, default=440.0, unit=MidiToHz)
}

///|
test "every ready part is the part of the engine" {
  let decay = (p : @moondsp.PatchBuilder[@moondsp.PatchControl]) => {
    p.decay(gate=p.gate(Gate), time=0.4)
  }
  plays_like(it("sine(note.pitch) * decay(400ms)"), p => {
    p.sine(pitch(p)) * decay(p)
  })
  plays_like(it("saw(110hz) * decay(0.4s)"), p => p.saw(110.0) * decay(p))
  plays_like(it("square(note.pitch / 2) * decay(0.4)"), p => {
    p.oscillator(pitch(p).gain(0.5), waveform=Square) * decay(p)
  })
  plays_like(it("triangle(note.pitch) * decay(time: 400ms)"), p => {
    p.oscillator(pitch(p), waveform=Triangle) * decay(p)
  })
  plays_like(it("sine(note.pitch, bend: 0.3 * sine(330)) * decay(400ms)"), p => {
    p.sine(pitch(p), phase=p.sine(330.0).gain(0.3)) * decay(p)
  })
  plays_like(it("(noise() + noise()) * decay(400ms)"), p => {
    (p.noise(seed=1) + p.noise(seed=2)) * decay(p)
  })
  plays_like(it("sine(note.pitch) * note.held"), p => {
    p.sine(pitch(p)) * p.adsr(gate=p.gate(Gate))
  })
  plays_like(
    it("saw(note.pitch) * adsr(10ms, 50ms, sustain: 0.4, release: 90ms)"),
    p => {
      p.saw(pitch(p)) *
      p.adsr(
        gate=p.gate(Gate),
        attack=0.01,
        decay=0.05,
        sustain=0.4,
        release=0.09,
      )
    },
  )
  plays_like(
    it("lowpass(saw(note.pitch), 300 + 3000 * decay(400ms), q: 3) * note.held"),
    p => {
      p
      .saw(pitch(p))
      .filter(
        mode=LowPass,
        cutoff_hz=p.constant(300.0) + decay(p).gain(3000.0),
        q=3.0,
      ) *
      p.adsr(gate=p.gate(Gate))
    },
  )
  plays_like(it("highpass(noise() * decay(400ms), 2000hz)"), p => {
    (p.noise(seed=1) * decay(p)).filter(
      mode=HighPass,
      cutoff_hz=2000.0,
      q=0.707,
    )
  })
  plays_like(it("bandpass(noise() * decay(400ms), note.pitch, 8)"), p => {
    (p.noise(seed=1) * decay(p)).filter(
      mode=BandPass,
      cutoff_hz=pitch(p),
      q=8.0,
    )
  })
}

///|
test "names, processes and numbers say what they stand for" {
  let two = (p : @moondsp.PatchBuilder[@moondsp.PatchControl]) => {
    let level = p.decay(gate=p.gate(Gate), time=0.25)
    (p.sine(220.0) * level + p.sine(440.0).gain(0.25) * level).gain(0.5)
  }
  plays_like(
    (
      #|// A comment, and /* another */
      #|process partial(pitch, level = 1) { output level * sine(pitch); }
      #|instrument it {
      #|  let fall = decay(0.5s - 250ms);
      #|  let never_heard = saw(note.pitch) * note.held;
      #|  output (sine(220) * fall + 0.25 * sine(-(-440)) * fall) / 2;
      #|}
    ),
    two,
  )
  // A named value is one part, also when it is used twice.
  plays_like(it("noise() * decay(200ms)"), p => {
    p.noise(seed=1) * p.decay(gate=p.gate(Gate), time=0.2)
  })
  plays_like(
    "process hiss() { output noise() * decay(200ms); } instrument it { let a = hiss(); output a + a; }",
    p => {
      let a = p.noise(seed=1) * p.decay(gate=p.gate(Gate), time=0.2)
      a + a
    },
  )
  plays_like(
    "process at(level = -0.5) { output level * sine(220); } " +
    it("(sine(note.pitch) - at()) * decay(200ms)"),
    p => {
      (p.sine(pitch(p)) + p.sine(220.0).gain(0.5)) *
      p.decay(gate=p.gate(Gate), time=0.2)
    },
  )
  plays_like(it("(sine(note.pitch) - sine(330)) * decay(200ms)"), p => {
    (p.sine(pitch(p)) + p.sine(330.0).gain(-1.0)) *
    p.decay(gate=p.gate(Gate), time=0.2)
  })
  // The name of a param is not one of the instrument, and a process may take
  // the name of a ready part below its line.
  plays_like(
    (
      #|process both(a, b) { let c = a + b; output c; }
      #|process sine(pitch) { output both(sine(pitch), b: 0.5 * sine(2 * pitch)); }
      #|instrument it { let c = 110hz; output sine(c) * decay(200ms); }
    ),
    p => {
      (p.sine(110.0) + p.sine(220.0).gain(0.5)) *
      p.decay(gate=p.gate(Gate), time=0.2)
    },
  )
}

///|
/// Where and why `text` is refused.
fn mistake(text : String) -> String {
  try @instrument.read(text, @sounds.standard()) catch {
    Mistake(at, message) => {
      let rest = text[at:].to_owned()
      "\{message} | \{rest[:rest.length().min(12)]}"
    }
  } noraise {
    _ => "accepted"
  }
}

///|
test "a mistake is reported at the word that makes it" {
  let written = [
    it("sine(note.pitch)"),
    it("1 - decay(1s)"),
    it("lowpass(noise(), 100hz) + decay(1s)"),
    it("lowpass(noise(), 100 * decay(1s))"),
    it("noise() * decay(1s) * level"),
    it("chorus(1) * decay(1s)"),
    it("sine() * decay(1s)"),
    it("sine(1, 2, 3) * decay(1s)"),
    it("sine(pitch: 1, 2) * decay(1s)"),
    it("sine(1, pitch: 2) * decay(1s)"),
    it("sine(tone: 1) * decay(1s)"),
    it("decay(note.pitch)"),
    it("decay(-1s)"),
    it("adsr(2h, 0, 0, 0)"),
    it("adsr(3601, 0, 0, 0)"),
    it("adsr(3600, -1, 0, 0)"),
    it("adsr(0, 0, 60ms * 100, 0)"),
    it("adsr(0, 0, 0, 3601)"),
    it("lowpass(noise(), 100, q: 0) * decay(1s)"),
    it("lowpass(noise(), 100, q: 1001) * decay(1s)"),
    it("decay(1s) / 0"),
    it("/* decay(1s)"),
    "process p() { output 1; } " + it("p * decay(1s)"),
    it("note.pitch(2)").replace(old="note.pitch", new="level"),
    it("decay(1s) / decay(2s)"),
    it("decay(100msec)"),
    it("decay(1s) * note.gain"),
    it("decay(1s"),
    it("decay(1s) * ;"),
    it("decay(1s) * output"),
    it("decay(1s) * あ"),
    "instrument it { let a = 1; let a = 2; output 0; }",
    "instrument it { let a = b; let b = 2; output 0; }",
    "instrument it { let a = 1; }",
    "instrument it { state a = 1; output 0; }",
    "instrument it { output 0; output 0; }",
    "instrument it { output 0;",
    "instrument let { output 0; }",
    "process note() { output 0; }",
    "instrument instrument { output 0; }",
    Array::makei(34, i => "instrument i\{i} { output 0; }").join("\r\n"),
    it("0") + " process p() { output 0; } s(\"it\")",
    it("0") + " process p() { output note.pitch; } ",
    "instrument it { output 0; } instrument it { output 0; }",
    "process p(a) { output a; } process p(b) { output b; }",
    "process p(a = b) { output a; }",
    "process p(a, b, a) { output a; }",
    "process p() { output note.pitch; } " + it("p()"),
    "process p(time = -1) { output decay(time); } " + it("p() * 1"),
    "process p(time) { output decay(time); } " + it("p(2 * note.pitch)"),
    "process p(a) { let b = a; output 1 / b; } " + it("p(1 - 1)"),
    it("decay(1s) * \{"9".repeat(39)}"),
    it("\{"9".repeat(20)} * \{"9".repeat(20)} * decay(1s)"),
    it("decay(1s) / 0.\{"0".repeat(39)}1"),
    it("decay(1s) * (\{"9".repeat(38)} + \{"9".repeat(38)} * 4)"),
    it("decay(1s) * (3\{"0".repeat(38)} + 3\{"0".repeat(38)})"),
    it("decay(1s) * (1 / 0.\{"0".repeat(39)}1)"),
    it("decay(1s)").replace(old="}", new="// the end"),
    "process p() { output p(); } " + it("p()"),
    "process p() { output q(); } process q() { output 0; } " + it("p()"),
  ]
  inspect(
    written.map(mistake).join("\n"),
    content=(
      #|this sound never stops; multiply it by 'decay(...)', 'adsr(...)' or 'note.held' | sine(note.pi
      #|this sound never stops; multiply it by 'decay(...)', 'adsr(...)' or 'note.held' | 1 - decay(1s
      #|this sound never stops; multiply it by 'decay(...)', 'adsr(...)' or 'note.held' | lowpass(nois
      #|this sound never stops; multiply it by 'decay(...)', 'adsr(...)' or 'note.held' | lowpass(nois
      #|there is no value 'level' above this line | level; }
      #|there is no process or part 'chorus' above this line | chorus(1) * 
      #|'sine' needs 'pitch' | sine() * dec
      #|'sine' takes no more than 2 values | 3) * decay(1
      #|a value without a name comes before the named ones | 2) * decay(1
      #|'pitch' is given twice | pitch: 2) * 
      #|'sine' has no 'tone' | tone: 1) * d
      #|'time' has to be a number that stays the same | note.pitch);
      #|'time' has to be from 0 to 3600 seconds, not -1 | -1s); }
      #|unknown unit 'h'; use 'hz', 's' or 'ms' | h, 0, 0, 0);
      #|'attack' has to be from 0 to 3600 seconds, not 3601 | 3601, 0, 0, 
      #|'decay' has to be from 0 to 3600 seconds, not -1 | -1, 0, 0); }
      #|'sustain' has to be from 0 to 1, not 6 | 60ms * 100, 
      #|'release' has to be from 0 to 3600 seconds, not 3601 | 3601); }
      #|'q' has to be from 0.0001 to 1000, not 0 | 0) * decay(1
      #|'q' has to be from 0.0001 to 1000, not 1001 | 1001) * deca
      #|nothing can be divided by 0 | 0; }
      #|expected a value, found a comment that does not end | /* decay(1s)
      #|there is no value 'p' above this line | p * decay(1s
      #|there is no process or part 'level' above this line | level(2); }
      #|nothing can be divided by a value that moves | decay(2s); }
      #|unknown unit 'msec'; use 'hz', 's' or 'ms' | msec); }
      #|a note has 'pitch' and 'held', found 'gain' | gain; }
      #|expected ')', found ';' | ; }
      #|expected a value, found ';' | ;; }
      #|expected a value, found 'output' | output; }
      #|expected a value, found 'あ' | あ; }
      #|'a' is already defined | a = 2; outpu
      #|there is no value 'b' above this line | b; let b = 2
      #|expected 'let' or 'output', found '}' | }
      #|expected 'let' or 'output', found 'state' | state a = 1;
      #|expected '}', found 'output' | output 0; }
      #|expected '}', found the end of the text | 
      #|'let' is a word of the notation; choose another name | let { output
      #|'note' is a word of the notation; choose another name | note() { out
      #|'instrument' is a word of the notation; choose another name | instrument {
      #|cannot register more than 61 entries in one catalog | i33 { output
      #|expected an instrument below the process, found 's' | s("it")
      #|a process cannot read a note; give it a param | note.pitch; 
      #|'it' is already defined | it { output 
      #|'p' is already defined | p(b) { outpu
      #|expected a number, found 'b' | b) { output 
      #|'a' is already defined | a) { output 
      #|a process cannot read a note; give it a param | note.pitch; 
      #|'time' has to be from 0 to 3600 seconds, not -1 | p() * 1; }
      #|'time' has to be a number that stays the same | 2 * note.pit
      #|nothing can be divided by 0 | 1 - 1); }
      #|this number is too large | 999999999999
      #|this number is too large | 999999999999
      #|this number is too large | 0.0000000000
      #|this number is too large | 4); }
      #|this number is too large | 300000000000
      #|this number is too large | 0.0000000000
      #|expected '}', found the end of the text | 
      #|there is no process or part 'p' above this line | p(); } instr
      #|there is no process or part 'q' above this line | q(); } proce
    ),
  )
}

///|
/// Processes that call the one above them `calls` times.
fn tower(height : Int32, calls : Int32) -> String {
  let text = StringBuilder()
  text.write_string("process p0() { output noise(); } ")
  for i in 1..<height {
    let call = "p\{i - 1}()"
    text.write_string(
      "process p\{i}() { output \{Array::make(calls, call).join("+")}; } ",
    )
  }
  text.write_string(it("p\{height - 1}() * decay(1s)"))
  text.to_string()
}

///|
test "a text that would take for ever or fill the stack is refused" {
  let texts = [
    tower(30, 2),
    tower(200, 1),
    it("(".repeat(8000)),
    it("-".repeat(8000) + "1"),
    "instrument it { " +
    Array::makei(100000, i => "let a\{i} = 0; ").join("") +
    "output 0; }",
    // Together too much, though each of them is not.
    tower(11, 2) + it("p10()*decay(1)").replace(old="it", new="other"),
  ]
  inspect(
    texts.map(mistake).join("\n"),
    content=(
      #|the instruments have more than 4096 calculations with every process written out | noise(); } p
      #|this is nested deeper than 128 with every process written out | p72(); } pro
      #|this is nested deeper than 128 | ((((((((((((
      #|this is nested deeper than 128 | ------------
      #|the instruments have more than 4096 calculations with every process written out | 0; let a4097
      #|the instruments have more than 4096 calculations with every process written out | 1s); }instru
    ),
  )
  // Long is not deep, for the player either.
  let long = "process a(x) { output x\{"+x".repeat(20)}; } " +
    "process b(x) { output a(a(a(a(a(x))))); } " +
    "process c(x) { output b(b(b(b(x)))); } " +
    it("c(c(c(c(c(c(noise())))))) * decay(1s)")
  let { sounds, .. } = @instrument.read(long, @sounds.standard())
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  ignore(@player.Player(context, sounds))
}

///|
test "the score keeps its place, and a text without instruments is all score" {
  let above = "process p() {\n output 1; } // é🎹\ninstrument it {\n  output p() * decay(1s);\n}"
  let score = "\n// 音\nbpm(90); s(\"it bd\")"
  let document = @instrument.read(above + score, @sounds.standard())
  assert_eq(document.score.length(), (above + score).length())
  assert_true(document.score.has_suffix(score))
  assert_eq(document.score.trim_start(), score.trim_start())
  assert_eq(
    document.score.split("\n").count(),
    (above + score).split("\n").count(),
  )
  assert_true(document.sounds.catalog().find("it") is Some(_))
  let plain = @instrument.read("s(\"instrument\")", @sounds.standard())
  assert_eq(plain.score, "s(\"instrument\")")
  assert_true(plain.sounds.catalog().find("it") is None)
}

///|
fn render(text : String) -> Array[Float] raise {
  let { score, sounds, } = @instrument.read(text, @sounds.standard())
  @render.audio(
    @mini.PlaybackInput::text(score, catalog=sounds.catalog()),
    length=Seconds(1.0),
    sounds~,
  )
  .samples()
  .to_owned()
}

///|
fn power(samples : Array[Float]) -> Double {
  samples.fold(init=0.0, (sum, y) => sum + y.to_double() * y.to_double())
}

///|
test "a score plays a written instrument and shapes it as any other sound" {
  let text = score => {
    it("0.3 * saw(note.pitch) * decay(400ms)") + " bpm(120); \{score}"
  }
  let plain = power(render(text("note(\"[c3,g3] eb3\").s(\"it\")")))
  assert_true(plain > 1.0)
  let half = power(render(text("note(\"[c3,g3] eb3\").s(\"it\").gain(0.5)")))
  assert_true((half / plain - 0.25).abs() < 0.001)
  let dark = power(render(text("note(\"[c3,g3] eb3\").s(\"it\").lpf(200)")))
  assert_true(dark < 0.6 * plain)
  let left = render(text("note(\"[c3,g3] eb3\").s(\"it\").pan(-1)"))
  for i, y in left {
    assert_true(i % 2 == 0 || y.abs() < 1.0e-6)
  }
  // By its name alone it plays C4, beside a built-in sound.
  assert_eq(render(text("s(\"it\")")), render(text("note(\"c4\").s(\"it\")")))
  assert_true(
    power(render(text("s(\"[it bd]*2\")"))) >
    power(render(text("s(\"[it ~]*2\")"))),
  )
}

///|
test "an instrument takes nothing from a score that does not play it" {
  let score = "bpm(120); s(\"bd sd\").room(0.3)"
  assert_eq(render(it("noise() * decay(1s)") + score), render(score))
}

///|
test "an instrument comes before a built-in sound with its name" {
  let own = "sine(note.pitch) * decay(50ms)"
  for name in ["bell", "tom", "bass", "bd", "piano_c4"] {
    let score = "bpm(120); s(\"\{name} sd\")"
    let text = "instrument \{name} { output \{own}; }"
    assert_eq(
      render(text + score),
      render(it(own) + score.replace(old=name, new="it")),
    )
    assert_true(render(text + score) != render(score))
  }
}

///|
test "an instrument called bd turns the others down" {
  let score = "bpm(120); s(\"bd\") + note(\"60\").s(\"organ\")"
  let own = "instrument bd { output 0.001 * sine(50hz) * decay(200ms); }"
  assert_true(render(own + score + ".duck(1)") != render(own + score))
}

///|
test "instruments can be read without a score" {
  let read = text => @instrument.read_instruments(text).keys().collect()
  assert_eq(read(it("0") + it("0").replace(old="it", new="other") + "\n"), [
    "it", "other",
  ])
  let at = try read(it("0") + " s(\"it\")") catch {
    @instrument.Mistake::Mistake(at, _) => at
  } noraise {
    _ => -1
  }
  assert_eq(at, it("0").length())
}
