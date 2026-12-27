///|
/// The voice of the sound `it` of a text against a patch made by hand: the same note, held for 200 ms of 1 s, sample by sample.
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
  "sound it(pitch) { output \{output}; }"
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
  plays_like(it("sine(pitch) * decay(0.4)"), p => p.sine(pitch(p)) * decay(p))
  for name in ["saw", "sawtooth"] {
    plays_like(it("\{name}(110) * decay(0.4)"), p => p.saw(110.0) * decay(p))
  }
  plays_like(it("square(pitch / 2) * decay(0.4)"), p => {
    p.oscillator(pitch(p).gain(0.5), waveform=Square) * decay(p)
  })
  for name in ["tri", "triangle"] {
    plays_like(it("\{name}(pitch) * decay(0.4)"), p => {
      p.oscillator(pitch(p), waveform=Triangle) * decay(p)
    })
  }
  plays_like(it("sine(pitch, 0.3 * sine(330)) * decay(0.4)"), p => {
    p.sine(pitch(p), phase=p.sine(330.0).gain(0.3)) * decay(p)
  })
  plays_like(it("(noise() + noise()) * decay(0.4)"), p => {
    (p.noise(seed=1) + p.noise(seed=2)) * decay(p)
  })
  plays_like(it("saw(pitch).lpf(300 + 3000 * decay(0.4), 3) * decay(0.4)"), p => {
    p
    .saw(pitch(p))
    .filter(
      mode=LowPass,
      cutoff_hz=p.constant(300.0) + decay(p).gain(3000.0),
      q=3.0,
    ) *
    decay(p)
  })
  plays_like(it("(noise() * decay(0.4)).hpf(2000)"), p => {
    (p.noise(seed=1) * decay(p)).filter(
      mode=HighPass,
      cutoff_hz=2000.0,
      q=0.707,
    )
  })
  plays_like(it("noise().bpf(pitch, 8).gain(decay(0.4)).gain(0.5)"), p => {
    (p.noise(seed=1).filter(mode=BandPass, cutoff_hz=pitch(p), q=8.0) * decay(p)).gain(
      0.5,
    )
  })
}

///|
test "a shape is as long as its parts say" {
  let shaped = (shape, by_hand) => {
    plays_like(it("sine(pitch) * \{shape}"), p => p.sine(pitch(p)) * by_hand(p))
  }
  shaped("attack(0.01).release(0.09)", p => {
    p.adsr(gate=p.gate(Gate), attack=0.01, release=0.09)
  })
  shaped("release(0.09).attack(0.01)", p => {
    p.shape(gate=p.gate(Gate), attack=0.01, release=0.09)
  })
  shaped("attack(0.01).decay(0.05).sustain(0.4).release(0.09)", p => {
    p.shape(
      gate=p.gate(Gate),
      attack=0.01,
      decay=0.05,
      sustain=0.4,
      release=0.09,
    )
  })
  shaped("hold(0.05).decay(0.3)", p => {
    p.shape(gate=p.gate(Gate), hold=0.05, decay=0.3)
  })
  shaped("sustain(0.5).release(0.1)", p => {
    p.shape(gate=p.gate(Gate), decay=0.0, sustain=0.5, release=0.1)
  })
  // It ends by itself, also in the middle of the note.
  shaped("attack(0.01).hold(0.1)", p => {
    p.shape(gate=p.gate(Gate), attack=0.01, hold=0.1, release=0.005)
  })
}

///|
test "what nothing brings to an end stops with its note" {
  let edge = (p : @moondsp.PatchBuilder[@moondsp.PatchControl]) => {
    p.shape(gate=p.gate(Gate), release=0.005)
  }
  plays_like(it("sine(pitch)"), p => p.sine(pitch(p)) * edge(p))
  plays_like(it("saw(pitch).lpf(100 + 900 * decay(1))"), p => {
    p
    .saw(pitch(p))
    .filter(
      mode=LowPass,
      cutoff_hz=p.constant(100.0) +
        p.decay(gate=p.gate(Gate), time=1.0).gain(900.0),
      q=0.707,
    ) *
    edge(p)
  })
  plays_like(it("sine(pitch) * attack(0.1)"), p => {
    p.sine(pitch(p)) * p.shape(gate=p.gate(Gate), attack=0.1) * edge(p)
  })
  // The level comes to 0.1, and not to 0.
  plays_like(it("sine(pitch) * (0.1 + decay(0.1))"), p => {
    p.sine(pitch(p)) *
    (p.constant(0.1) + p.decay(gate=p.gate(Gate), time=0.1)) *
    edge(p)
  })
  // These come to 0 by themselves.
  plays_like(it("sine(pitch) * (1 - (1 - decay(0.4)))"), p => {
    p.sine(pitch(p)) *
    (
      p.constant(1.0) +
      (p.constant(1.0) + p.decay(gate=p.gate(Gate), time=0.4).gain(-1.0)).gain(
        -1.0,
      )
    )
  })
  plays_like(it("(sine(pitch) * decay(0.4) + 0 * noise()).lpf(500)"), p => {
    (p.sine(pitch(p)) * p.decay(gate=p.gate(Gate), time=0.4) +
    p.noise(seed=1).gain(0.0)).filter(mode=LowPass, cutoff_hz=500.0, q=0.707)
  })
}

///|
test "names, sounds and numbers say what they stand for" {
  let two = (p : @moondsp.PatchBuilder[@moondsp.PatchControl]) => {
    let level = p.decay(gate=p.gate(Gate), time=0.25)
    (p.sine(220.0) * level + p.sine(440.0).gain(0.25) * level).gain(0.5)
  }
  plays_like(
    (
      #|// A comment, and /* another */
      #|sound partial(pitch, level = 1) { output level * sine(pitch); }
      #|sound it(pitch) {
      #|  let fall = decay(0.5 - 0.25);
      #|  let never_heard = saw(pitch) * release(1);
      #|  output (sine(220) * fall + 0.25 * sine(-(-440)) * fall) / 2;
      #|}
    ),
    two,
  )
  // A named value is one part, also when it is used twice.
  plays_like(
    "sound hiss() { output noise() * decay(0.2); } sound it() { let a = hiss(); output a + a; }",
    p => {
      let a = p.noise(seed=1) * p.decay(gate=p.gate(Gate), time=0.2)
      a + a
    },
  )
  plays_like(
    "sound at(level = -0.5) { output level * sine(220); } " +
    it("(sine(pitch) - at()) * decay(0.2)"),
    p => {
      (p.sine(pitch(p)) + p.sine(220.0).gain(0.5)) *
      p.decay(gate=p.gate(Gate), time=0.2)
    },
  )
  // An input of one sound is not known in another, and a sound may take the
  // name of a ready part below its line.
  plays_like(
    (
      #|sound both(a, b) { let c = a + b; output c; }
      #|sound sine(pitch) { output both(sine(pitch), 0.5 * sine(2 * pitch)); }
      #|sound it() { let c = 110; output sine(c) * decay(0.2); }
    ),
    p => {
      (p.sine(110.0) + p.sine(220.0).gain(0.5)) *
      p.decay(gate=p.gate(Gate), time=0.2)
    },
  )
  // What stands before the dot is `signal`, wherever it is among the inputs.
  plays_like(
    (
      #|sound dark(amount, signal, q = 0.707) { output amount * signal.lpf(400, q); }
      #|sound it(pitch) { output -saw(pitch).dark(0.5) * decay(0.2); }
    ),
    p => {
      p
      .saw(pitch(p))
      .filter(mode=LowPass, cutoff_hz=400.0, q=0.707)
      .gain(0.5)
      .gain(-1.0) *
      p.decay(gate=p.gate(Gate), time=0.2)
    },
  )
}

///|
test "a sound can be played and be a part of another" {
  let text =
    #|sound bell(pitch = 440, level = decay(0.3)) { output sine(pitch) * level; }
    #|sound dark(signal) { output signal.lpf(300); }
    #|sound it(pitch) { output bell(pitch) + bell(2 * pitch, decay(0.1)).dark(); }
  plays_like(text, p => {
    p.sine(pitch(p)) * p.decay(gate=p.gate(Gate), time=0.3) +
    (p.sine(pitch(p).gain(2.0)) * p.decay(gate=p.gate(Gate), time=0.1)).filter(
      mode=LowPass,
      cutoff_hz=300.0,
      q=0.707,
    )
  })
  let { sounds, .. } = @instrument.read(text, @sounds.standard())
  let catalog = sounds.catalog()
  let bell = catalog.find("bell").unwrap()
  assert_true((bell.root.midi() - 69.0).abs() < 1.0e-9)
  assert_eq(catalog.find("it").unwrap().root.midi(), 60.0)
  // No note gives it what it works on.
  assert_true(catalog.find("dark") is None)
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
    it("noise() * decay(1) * level"),
    it("chorus(1) * decay(1)"),
    it("sine() * decay(1)"),
    it("sine(1, 2, 3)"),
    it("sine(1, bend: 2)"),
    it("sine(110hz)"),
    it("decay(20ms)"),
    it("lpf(2000, saw(pitch))"),
    it("saw(pitch).lpf()"),
    it("saw(pitch).lpf(1, 2, 3)"),
    it("pitch.saw()"),
    it("saw(pitch).chorus(1)"),
    it("saw(pitch).2"),
    it("saw(pitch).lpf * 2"),
    it("decay(pitch)"),
    it("decay()"),
    it("decay * 2"),
    it("decay(1, 2)"),
    it("decay(1).attack(0).decay(2)"),
    it("decay(-1)"),
    it("attack(3601)"),
    it("sustain(6).release(1)"),
    it("release(3601)"),
    it("hold(-1)"),
    it("noise().lpf(100, 0)"),
    it("noise().lpf(100, 1001)"),
    it("noise().lpf(100, decay(1))"),
    it("decay(1) / 0"),
    it("/* decay(1)"),
    "sound p() { output 1; } " + it("p * decay(1)"),
    it("decay(1) / decay(2)"),
    it("decay(1"),
    it("decay(1) * ;"),
    it("decay(1) * output"),
    it("decay(1) * あ"),
    "sound it { output 0; }",
    "sound it() { let a = 1; let a = 2; output 0; }",
    "sound it() { let a = b; let b = 2; output 0; }",
    "sound it() { let a = 1; }",
    "sound it() { state a = 1; output 0; }",
    "sound it() { output 0; output 0; }",
    "sound it() { output 0;",
    "sound let() { output 0; }",
    "sound sound() { output 0; }",
    "sound it(attack) { output 0; }",
    Array::makei(34, i => "sound i\{i}() { output 0; }").join("\r\n"),
    "sound it() { output 0; } sound it() { output 0; }",
    "sound p(a = b) { output a; }",
    "sound p(a, b, a) { output a; }",
    "sound p(a) { let a = 1; output a; }",
    "sound it(pitch = 0) { output sine(pitch); }",
    "sound it(pitch = decay(1)) { output sine(pitch); }",
    "sound p(time = -1) { output decay(time); } " + it("p() * 1"),
    "sound p(time) { output decay(time); } " + it("p(2 * pitch)"),
    "sound p(a) { let b = a; output 1 / b; } " + it("p(1 - 1)"),
    it("decay(1) * \{"9".repeat(39)}"),
    it("\{"9".repeat(20)} * \{"9".repeat(20)} * decay(1)"),
    it("decay(1) / 0.\{"0".repeat(39)}1"),
    it("decay(1) * (\{"9".repeat(38)} + \{"9".repeat(38)} * 4)"),
    it("decay(1) * (3\{"0".repeat(38)} + 3\{"0".repeat(38)})"),
    it("decay(1) * (1 / 0.\{"0".repeat(39)}1)"),
    it("decay(1)").replace(old="}", new="// the end"),
    "sound p() { output p(); } " + it("p()"),
    "sound p() { output q(); } sound q() { output 0; } " + it("p()"),
  ]
  inspect(
    written.map(mistake).join("\n"),
    content=(
      #|there is no value 'level' above this line | level; }
      #|there is no sound 'chorus' above this line | chorus(1) * 
      #|'sine' needs 'pitch' | sine() * dec
      #|'sine' takes no more than 2 values | 3); }
      #|values have no names here; write them in the order of the inputs | bend: 2); }
      #|write '110hz' as a plain number; a time is in seconds and a pitch in hertz | 110hz); }
      #|write '20ms' as a plain number; a time is in seconds and a pitch in hertz | 20ms); }
      #|'lpf' works on a sound, which is written before it: x.lpf(cutoff, q) | lpf(2000, sa
      #|'lpf' needs 'cutoff' | lpf(); }
      #|'lpf' takes no more than 2 values | 3); }
      #|'saw' does not work on a sound: it has no 'signal' | saw(); }
      #|there is no sound 'chorus' above this line | chorus(1); }
      #|expected the name of a sound, found '2' | 2; }
      #|expected '(', found '*' | * 2; }
      #|'decay' has to be a number that stays the same | pitch); }
      #|'decay' takes one number | decay(); }
      #|expected '(', found '*' | * 2; }
      #|'decay' takes one number | decay(1, 2);
      #|'decay' is given twice | decay(2); }
      #|'decay' has to be from 0 to 3600 seconds, not -1 | -1); }
      #|'attack' has to be from 0 to 3600 seconds, not 3601 | 3601); }
      #|'sustain' has to be from 0 to 1, not 6 | 6).release(1
      #|'release' has to be from 0 to 3600 seconds, not 3601 | 3601); }
      #|'hold' has to be from 0 to 3600 seconds, not -1 | -1); }
      #|'q' has to be from 0.0001 to 1000, not 0 | 0); }
      #|'q' has to be from 0.0001 to 1000, not 1001 | 1001); }
      #|'q' has to be a number that stays the same | decay(1)); }
      #|nothing can be divided by 0 | 0; }
      #|expected a value, found a comment that does not end | /* decay(1);
      #|there is no value 'p' above this line | p * decay(1)
      #|nothing can be divided by a value that moves | decay(2); }
      #|expected ')', found ';' | ; }
      #|expected a value, found ';' | ;; }
      #|expected a value, found 'output' | output; }
      #|expected a value, found 'あ' | あ; }
      #|expected '(', found '{' | { output 0; 
      #|'a' is already defined | a = 2; outpu
      #|there is no value 'b' above this line | b; let b = 2
      #|expected 'let' or 'output', found '}' | }
      #|expected 'let' or 'output', found 'state' | state a = 1;
      #|expected '}', found 'output' | output 0; }
      #|expected '}', found the end of the text | 
      #|'let' is a word of the notation; choose another name | let() { outp
      #|'sound' is a word of the notation; choose another name | sound() { ou
      #|'attack' is a word of the notation; choose another name | attack) { ou
      #|cannot register more than 61 entries in one catalog | i33() { outp
      #|'it' is already defined | it() { outpu
      #|expected a number or a shape, found 'b' | b) { output 
      #|'a' is already defined | a) { output 
      #|'a' is already defined | a = 1; outpu
      #|a pitch by itself is a number of hertz above 0 | 0) { output 
      #|a pitch by itself is a number of hertz above 0 | decay(1)) { 
      #|'decay' has to be from 0 to 3600 seconds, not -1 | -1) { output
      #|'decay' has to be a number that stays the same | 2 * pitch); 
      #|nothing can be divided by 0 | 1 - 1); }
      #|this number is too large | 999999999999
      #|this number is too large | 999999999999
      #|this number is too large | 0.0000000000
      #|this number is too large | 4); }
      #|this number is too large | 300000000000
      #|this number is too large | 0.0000000000
      #|expected '}', found the end of the text | 
      #|there is no sound 'p' above this line | p(); } sound
      #|there is no sound 'q' above this line | q(); } sound
    ),
  )
}

///|
/// Sounds that call the one above them `calls` times.
fn tower(height : Int32, calls : Int32) -> String {
  let text = StringBuilder()
  text.write_string("sound p0(x) { output noise(); } ")
  for i in 1..<height {
    let call = "p\{i - 1}(x)"
    text.write_string(
      "sound p\{i}(x) { output \{Array::make(calls, call).join("+")}; } ",
    )
  }
  text.write_string(it("p\{height - 1}(0) * decay(1)"))
  text.to_string()
}

///|
test "a text that would take for ever or fill the stack is refused" {
  let texts = [
    tower(30, 2),
    tower(200, 1),
    it("(".repeat(8000)),
    it("-".repeat(8000) + "1"),
    "sound it() { " +
    Array::makei(100000, i => "let a\{i} = 0; ").join("") +
    "output 0; }",
    // Together too much, though each of them is not.
    tower(11, 2) + it("p10(0)*decay(1)").replace(old="it", new="other"),
  ]
  inspect(
    texts.map(mistake).join("\n"),
    content=(
      #|the sounds have more than 4096 calculations with every call written out | p5(x); } sou
      #|this is nested deeper than 128 with every call written out | x); } sound 
      #|this is nested deeper than 128 | ((((((((((((
      #|this is nested deeper than 128 | ------------
      #|the sounds have more than 4096 calculations with every call written out | 0; let a4097
      #|the sounds have more than 4096 calculations with every call written out | p1(x)+p1(x);
    ),
  )
  // Long is not deep, for the player either.
  let long = "sound a(x) { output x\{"+x".repeat(20)}; } " +
    "sound b(x) { output a(a(a(a(a(x))))); } " +
    "sound c(x) { output b(b(b(b(x)))); } " +
    it("c(c(c(c(c(c(noise())))))) * decay(1)")
  let { sounds, .. } = @instrument.read(long, @sounds.standard())
  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  ignore(@player.Player(context, sounds))
}

///|
test "the score keeps its place, and a text without sounds is all score" {
  let above = "sound p() {\n output 1; } // é🎹\nsound it() {\n  output p() * decay(1);\n}"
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
  let plain = @instrument.read("sound (1)", @sounds.standard())
  assert_eq(plain.score, "sound (1)")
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
test "a score plays a written sound and shapes it as any other sound" {
  let text = score => {
    it("0.3 * saw(pitch) * decay(0.4)") + " bpm(120); \{score}"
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
test "a sound takes nothing from a score that does not play it" {
  let score = "bpm(120); s(\"bd sd\").room(0.3)"
  assert_eq(render(it("noise() * decay(1)") + score), render(score))
}

///|
test "a sound comes before a built-in sound with its name" {
  let own = "sine(pitch) * decay(0.05)"
  for name in ["bell", "tom", "bass", "bd", "piano_c4"] {
    let score = "bpm(120); s(\"\{name} sd\")"
    let text = "sound \{name}(pitch) { output \{own}; }"
    assert_eq(
      render(text + score),
      render(it(own) + score.replace(old=name, new="it")),
    )
    assert_true(render(text + score) != render(score))
  }
}

///|
test "a sound called bd turns the others down" {
  let score = "bpm(120); s(\"bd\") + note(\"60\").s(\"organ\")"
  let own = "sound bd() { output 0.001 * sine(50) * decay(0.2); }"
  assert_true(render(own + score + ".duck(1)") != render(own + score))
}

///|
test "sounds can be read without a score" {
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

///|
test "attack, hold and release of a score change the level of a sound" {
  let sound = level => {
    "sound it(pitch, level = \{level}) { output 0.3 * saw(pitch) * level; } "
  }
  let play = (level, more) => {
    render(sound(level) + "bpm(240); note(\"c3 ~\").s(\"it\")\{more}")
  }
  let changed = [
    (".attack(0.05)", "attack(0.05).release(0.1)"),
    (".release(0.3)", "attack(0.01).release(0.3)"),
    (
      ".attack(0.0625).hold(0.125).release(0.3)", "attack(0.0625).hold(0.125).release(0.3)",
    ),
  ]
  for each in changed {
    let (more, level) = each
    let got = play("attack(0.01).release(0.1)", more)
    assert_eq(got, play(level, ""), msg=more)
    assert_true(got != play("attack(0.01).release(0.1)", ""), msg=more)
  }
  assert_eq(
    play("attack(0.01).hold(0.05).release(0.1)", ".hold(0.2)"),
    play("attack(0.01).hold(0.2).release(0.1)", ""),
  )
  assert_eq(
    play("attack(0.01).decay(0.1).sustain(0.5).release(0.1)", ".attack(0.1)"),
    play("attack(0.1).decay(0.1).sustain(0.5).release(0.1)", ""),
  )
}

///|
test "an input of a sound is a method of the score" {
  let text = more => {
    "sound it(pitch, open = 900, fall = 0.3, width = 0.5) { " +
    "output 0.3 * (saw(pitch) + width * saw(2 * pitch)).lpf(open) * decay(fall); } " +
    "bpm(240); note(\"c3 e3\").s(\"it\")\{more}"
  }
  let fixed = (open, fall) => {
    render(
      text("")
      .replace(old="open = 900", new="open = \{open}")
      .replace(old="fall = 0.3", new="fall = \{fall}"),
    )
  }
  let plain = render(text(""))
  assert_eq(render(text(".open(400)")), fixed("400", "0.3"))
  assert_eq(render(text(".fall(0.05)")), fixed("900", "0.05"))
  assert_true(fixed("400", "0.3") != plain && fixed("900", "0.05") != plain)
  assert_eq(render(text(".param(\"open\", 400)")), fixed("400", "0.3"))
  // The later one of two holds.
  assert_eq(render(text(".open(100).open(400)")), fixed("400", "0.3"))
  // By a pattern, a signal, and in what is done now and then.
  assert_eq(
    render(text(".open(\"400 900\")")),
    render(
      text("").replace(old="note(\"c3 e3\").s(\"it\")", new="") +
      "note(\"c3 ~\").s(\"it\").open(400) + note(\"~ e3\").s(\"it\")",
    ),
  )
  assert_true(render(text(".open(saw.range(100, 4000))")) != plain)
  assert_eq(render(text(".every(1, open(400))")), fixed("400", "0.3"))
  assert_eq(
    render(text(".every(64, rev().open(400)).open(900)")).length(),
    plain.length(),
  )
}

///|
test "a score gives a sound another level" {
  let first = "attack(0.01).hold(0.05).release(0.1)"
  let sound = level => {
    "sound it(pitch, level = \{level}) { output 0.3 * saw(pitch) * level; } "
  }
  let play = (level, score) => render(sound(level) + "bpm(240); " + score)
  let one = "note(\"c3 ~\").s(\"it\")"
  // Nothing is left of the shape that it had, also of a part that is not written.
  let shapes = [
    "attack(0.0625).release(0.3)", "release(0.3)", "attack(0.02).decay(0.1)", "decay(0.2).sustain(0.5).release(0.1)",
    "sustain(0.25)", "hold(0.125).decay(0.2)",
  ]
  for shape in shapes {
    let expected = play(shape, one)
    assert_true(expected != play(first, one), msg=shape)
    assert_eq(play(first, "\{one}.level(\{shape})"), expected, msg=shape)
    assert_eq(
      play(first, "let own = \{shape}; \{one}.level(own)"),
      expected,
      msg=shape,
    )
    assert_eq(
      play(first, "let own = \{shape}; \{one}.level(\"own\")"),
      expected,
      msg=shape,
    )
    assert_eq(
      play(first, "\{one}.every(1, level(\{shape}))"),
      expected,
      msg=shape,
    )
  }
  // One for each note, and a number for a level that stays.
  let two = "note(\"c3 e3\").s(\"it\")"
  assert_eq(
    play(
      first,
      "let short = decay(0.05); let long = release(0.2); \{two}.level(\"short long\")",
    ),
    play(
      first, "note(\"c3 ~\").s(\"it\").level(decay(0.05)) + note(\"~ e3\").s(\"it\").level(release(0.2))",
    ),
  )
  assert_eq(
    play(first, "let short = decay(0.05); \{two}.level(\"short 0.5\")"),
    play(
      first, "note(\"c3 ~\").s(\"it\").level(decay(0.05)) + note(\"~ e3\").s(\"it\").level(0.5)",
    ),
  )
  let loud = play(first, "\{one}.level(1)")
  let half = play(first, "\{one}.level(0.5)")
  assert_true((power(half) / power(loud) - 0.25).abs() < 0.001)
  assert_eq(play(first, "\{one}.level(\"1 1\")"), loud)
  assert_true(play(first, "\{one}.level(tri.range(0, 1))") != loud)
  // The methods of the score go on changing what `.level` gave.
  assert_eq(
    play(first, "\{one}.level(release(0.3)).attack(0.0625)"),
    play("attack(0.0625).release(0.3)", one),
  )
  // The built-in sounds are written the same way.
  let organ = "bpm(240); note(\"c3 ~\").s(\"organ\")"
  assert_eq(
    render("\{organ}.level(attack(0.005).release(0.05))"),
    render(organ),
  )
  assert_true(render("\{organ}.level(decay(0.05))") != render(organ))
}

///|
test "a score that plays a part of other sounds hears why it cannot" {
  let texts = [
    "sound deep(pitch, open) { output saw(pitch).lpf(open); } s(\"deep\")", "sound soft(signal) { output signal.lpf(900); } s(\"soft\")",
    // It does not fall back to the built-in one.
     "sound bell(pitch, open) { output saw(pitch).lpf(open); } s(\"bell\")",
  ]
  inspect(
    texts.map(refusal).join("\n"),
    content=(
      #|position 60: a note cannot play 'deep': its input 'open' has no value of its own, as in open = 1
      #|position 50: a note cannot play 'soft': it works on another sound, inside a sound, as in saw(pitch).soft()
      #|position 60: a note cannot play 'bell': its input 'open' has no value of its own, as in open = 1
    ),
  )
}

///|
test "what an input is by itself can use the inputs before it" {
  let play = text => render(text + " bpm(240); note(\"c3\").s(\"it\")")
  let expected = play("sound it(pitch) { output sine(pitch) * decay(0.2); }")
  for
    text in [
      "sound it(pitch, t = 0.2, env = decay(t)) { output sine(pitch) * env; }", "sound hit(x, t = 0.2, env = decay(t)) { output sine(x) * env; } sound it(pitch, x = 5) { output hit(pitch); }",
    ] {
    assert_eq(play(text), expected, msg=text)
  }
  inspect(
    [
      "sound it(pitch, t = 0.2, level = decay(t)) { output sine(pitch) * level; }",
      "sound it(pitch, env = decay(env)) { output sine(pitch) * env; }", "sound it(pitch, env = decay(t), t = 1) { output sine(pitch) * env; }",
      "sound it(pitch, s = 1) { output sine(pitch); }",
    ]
    .map(mistake)
    .join("\n"),
    content=(
      #|the shape of 'level' is made of numbers, as the score can replace it; to use an input, write the shape in the output | t)) { output
      #|there is no value 'env' above this line | env)) { outp
      #|there is no value 't' above this line | t), t = 1) {
      #|'s' chooses the sound of a note in a score; choose another name | s = 1) { out
    ),
  )
}

///|
test "methods in the brackets of methods do not overflow the stack" {
  let deep = "sound f(signal, x) { output signal * x; } sound it() { output " +
    "1.f(".repeat(1500) +
    "1" +
    ")".repeat(1500) +
    "; }"
  assert_true(mistake(deep).contains("nested deeper than 128"))
  assert_eq(
    mistake(deep.replace_all(old="1.f(", new="1 .f(")).is_empty(),
    false,
  )
}

///|
test "a sound whose numbers only seem to cancel out still stops" {
  for rest in ["16777217 - 16777216 - 1", "8000.1 + 0.2 - 8000.3", "1 - 1"] {
    let heard = render(
      "sound it() { output sine(440) * (decay(0.01) + \{rest}); } bpm(240); s(\"it ~ ~ ~\")",
    )
    // Its step is a quarter of a second, and the cycle a second.
    let quiet = heard[heard.length() / 2:].to_owned()
    assert_true(quiet.all(y => y.abs() < 1.0e-6), msg=rest)
  }
}

///|
test "numbers are written as in Mini" {
  let play = numbers => {
    render("sound it(pitch) { output \{numbers}; } note(\"c3\").s(\"it\")")
  }
  let expected = play("0.3 * sine(pitch) * decay(0.25)")
  for
    written in [
      ".3 * sine(pitch) * decay(.25)", "1. * sine(pitch).gain(.3) * decay(0.25)",
      "0.3 * (1.gain(1.) * sine(pitch)) * decay(0.25)", "0.3 * (1./* c */gain(1.) * sine(pitch)) * decay(0.25)",
    ] {
    assert_eq(play(written), expected, msg=written)
  }
}

///|
test "a named shape does not hide what comes after it" {
  let first = "let a = decay(0.1); s(\"organ\").level(a)"
  for
    more in [
      " + s(\"bd\")", ".gain(sine)", ".every(2, gain(\"0.5 1\")) + note(\"c3\")",
    ] {
    assert_eq(
      render(first + more),
      render(first.replace(old="level(a)", new="level(decay(0.1))") + more),
      msg=more,
    )
  }
}

///|
test "a shape is chosen when its note starts, and stays" {
  let sound = level => {
    "sound it(pitch, level = \{level}) { output 0.3 * saw(pitch) * level; } bpm(480); "
  }
  // The second name comes over a rest, while the first note still sounds.
  for
    pair in [
      ("decay(1)", "release(0.05)"),
      ("release(0.5)", "release(0.01)"),
      ("attack(0.2).release(0.4)", "sustain(0.1)"),
      // A number in quotes is a shape too.
      ("decay(1)", "0"),
      ("0", "1"),
      ("0.5", "release(0.3)"),
    ] {
    let shape = (text : String) => {
      if text.length() < 4 {
        "sustain(\{text})"
      } else {
        text
      }
    }
    let (a, b) = pair
    let word = (name, text : String) => {
      if text.length() < 4 {
        text
      } else {
        name
      }
    }
    assert_eq(
      render(
        sound("release(0.1)") +
        "let a = \{shape(a)}; let b = \{shape(b)}; note(\"c3 ~\").s(\"it\").level(\"\{word("a", a)} \{word("b", b)}\")",
      ),
      render(sound(shape(a)) + "note(\"c3 ~\").s(\"it\")"),
      msg=a,
    )
  }
}

///|
test "a level from the score is as one of the sound, also where notes are cut or changed" {
  let sound = level => {
    "sound it(pitch, level = \{level}) { output 0.3 * saw(pitch) * level; } bpm(240); "
  }
  let shapes = [
    "decay(0.4)", "release(0.2)", "attack(0.02).release(0.1)", "sustain(0.5).release(0.1)",
    "hold(0.05).release(0.1)", "attack(0.01).hold(0.02).decay(0.1)",
  ]
  let more = [
    ".gate(0)", ".gate(0.3)", ".every(2, rev())", ".every(1, rev())", ".off(1/8, transpose(7))",
    ".jux(fast(2))", ".attack(0.03)", ".release(0.05)", ".hold(0.04)", ".superimpose(late(0.1))",
  ]
  for shape in shapes {
    for each in more {
      let phrase = "note(\"c3 [e3,g3] ~ c4*2\").s(\"it\")"
      assert_eq(
        render(sound("release(1)") + "\{phrase}.level(\{shape})\{each}"),
        render(sound(shape) + phrase + each),
        msg="\{shape} \{each}",
      )
    }
  }
}

///|
test "a note without a length lasts as long as its hold" {
  let sound = level => {
    "sound it(pitch, level = \{level}) { output 0.3 * saw(pitch) * level; } bpm(240); "
  }
  let play = (level, more) => {
    render(sound(level) + "note(\"c3 ~\").s(\"it\")\{more}")
  }
  let is_silent = samples => power(samples) == 0.0
  for
    shape in [
      "decay(0.4)", "release(0.2)", "sustain(0.5)", "attack(0.1).decay(0.1).sustain(0.5).release(0.1)",
    ] {
    assert_true(is_silent(play(shape, ".gate(0)")), msg=shape)
    assert_true(
      is_silent(play("release(1)", ".level(\{shape}).gate(0)")),
      msg=shape,
    )
    assert_true(
      is_silent(play("release(1)", ".hold(0.1).level(\{shape}).gate(0)")),
      msg=shape,
    )
    // Written on the score, in the shape or in the sound, a hold is one hold.
    let held = play("hold(0.05).\{shape}", ".gate(0)")
    assert_false(is_silent(held), msg=shape)
    assert_eq(play(shape, ".hold(0.05).gate(0)"), held, msg=shape)
    assert_eq(play(shape, ".gate(0).hold(0.05)"), held, msg=shape)
    assert_eq(
      play("release(1)", ".level(\{shape}).hold(0.05).gate(0)"),
      held,
      msg=shape,
    )
    assert_eq(
      play("release(1)", ".level(hold(0.05).\{shape}).gate(0)"),
      held,
      msg=shape,
    )
  }
  // Without a fall, the length of the step makes no difference.
  for sound in ["organ", "epiano", "brass", "flute"] {
    let score = "bpm(240); note(\"c3 ~\").s(\"\{sound}\").level(attack(0.01).release(0.1)).hold(0.05)"
    assert_eq(render(score + ".gate(0)"), render(score), msg=sound)
  }
}

///|
test "without a fall, a shape rises to its sustain" {
  let play = more => render("bpm(240); note(\"c3 ~\").s(\"organ\")\{more}")
  let half = play(".level(attack(0.1).sustain(0.5))")
  assert_eq(play(".level(0.5).attack(0.1)"), half)
  assert_eq(play(".level(\"0.5\").attack(0.1)"), half)
  let whole = play(".level(attack(0.1))")
  for i, y in half {
    assert_true((y + y - whole[i]).abs() < 1.0e-4)
  }
}

///|
test "a method of a chord stays what it is, also when a sound has an input of its name" {
  for
    each in [
      ("range", "\"C3 C5\""),
      ("spacing", "\"drop2\""),
      ("top", "\"C\""),
      ("bass", "\"root\""),
      ("voiceLead", ""),
    ] {
    let (name, value) = each
    let own = "sound it(pitch, \{name} = 0.1) { output \{name} * sine(pitch) * decay(0.2); } bpm(240); "
    let score = "chord(\"C F\").\{name}(\{value}).s(\"organ\")"
    assert_eq(render(own + score), render("bpm(240); " + score), msg=name)
    assert_eq(
      render(own + "s(\"it\").\{name}(0.3)"),
      render(own + "s(\"it\").param(\"\{name}\", 0.3)"),
      msg=name,
    )
  }
}

///|
test "a name that says two things on one pattern is refused" {
  let own = "sound it(pitch, gain = 1, open = 1) { output gain * open * sine(pitch); } "
  let start = own.length()
  inspect(
    [
      "s(\"it organ\").gain(0)", "stack(s(\"bd\"), s(\"it\")).every(2, gain(0))",
      "s(\"it organ\").open(0)", "s(\"it\").gain(0) + s(\"organ\").gain(0)",
    ]
    .map(score => refusal(own + score))
    .join("\n") +
    "\n\{start}",
    content=(
      #|position 88: 'gain' is an input of 'it' and a method of Mini for 'organ'; write it on each of them before you put them together
      #|position 107: 'gain' is an input of 'it' and a method of Mini for 'bd'; write it on each of them before you put them together
      #|accepted
      #|accepted
      #|74
    ),
  )
}

///|
test "a gap in the pattern of a level leaves the note as it is" {
  let score = more => "let a = decay(0.04); bpm(240); s(\"organ*4\")\{more}"
  assert_eq(render(score(".level(\"a(0,8)\")")), render(score("")))
  let some = render(score(".level(\"a(1,4)\")"))
  assert_true(some != render(score("")) && some != render(score(".level(a)")))
  assert_eq(render(score(".level(\"a(4,4)\")")), render(score(".level(a)")))
}

///|
test "a method of Mini stays what it is on the other sounds" {
  let own = "sound it(pitch, room = 0, slow = 1) { output (0.1 + room) * sine(pitch) * decay(0.2 * 1) + 0 * slow; } bpm(240); "
  for
    each in [
      "s(\"organ\").room(0.4)", "s(\"organ bd\").slow(2)", "s(\"organ*4\").every(2, room(\"0 0.5\"))",
      "s(\"organ\").room(sine) + s(\"bd\").gain(tri)",
    ] {
    assert_eq(render(own + each), render("bpm(240); " + each), msg=each)
  }
  assert_eq(
    render(own + "s(\"it\").room(0.3) + s(\"organ\").room(0.3)"),
    render(own + "s(\"it\").param(\"room\", 0.3) + s(\"organ\").room(0.3)"),
  )
}

///|
test "a level that a sound cannot take is refused" {
  let sounds = "sound it(pitch, level = release(0.1)) { output sine(pitch) * level; } " +
    "sound flat(pitch, level = 0.5) { output sine(pitch) * level; } " +
    "sound hit(pitch) { output sine(pitch) * decay(0.2); } "
  assert_eq(refusal(sounds + "s(\"flat\").level(\"0.2 1\")"), "accepted")
  let refused = [
    "s(\"flat\").level(decay(0.1))", "s(\"hit\").level(0.5)", "s(\"bd\").level(0.5)",
    "s(\"it bd\").level(decay(0.1))", "s(\"it bd\").level(0.5)", "s(\"hit\").release(0.1)",
    "s(\"hit marimba\").attack(0.1)", "s(\"it\").level(decay(0.1).decay(0.2))", "s(\"it\").level(decay(-1))",
    "s(\"it\").level(decay(0.1).lpf(200))", "s(\"it\").level(\"short\")", "s(\"it\").level(\"decay\")",
    "s(\"it\").level(\"tri\")", "let short = decay(0.1); short", "let short = decay(0.1); let short = s(\"it\"); short",
    "let short = decay(0.1); s(\"it\").open(short)", "s(\"it\").level(0.5).s(\"triangle\")",
    "s(\"it\").level(\"0.5 1.5\")", "s(\"it\").level(attack(86400))", "s(\"it\").level(2)",
    "s(\"it\").level(tri.range(0, 2))", "s(\"it\").attack(3601)", "s(\"it\").hold(\"0.1 3601\")",
    "s(\"it bd\").release(sine.range(0, 3601))",
  ]
  let start = sounds.length()
  let lines = refused.map(score => {
    refusal(sounds + score).replace(old="position ", new="")
  })
  inspect(
    lines.join("\n") + "\n\{start}",
    content=(
      #|197: the input 'level' of 'flat' is a number and takes no shape
      #|196: no control named 'level' on 'hit'
      #|195: no control named 'level' on 'bd'
      #|198: 'bd' has no level that a score can shape; give .level(...) only to sounds that have one
      #|198: 'bd' has no level that a score can shape; give .level(...) only to sounds that have one
      #|196: .release(...) changes nothing here: there is no level to shape in 'hit'
      #|204: .attack(...) changes nothing here: there is no level to shape in 'hit' or 'marimba'
      #|212: 'decay' is given twice
      #|201: decay() in a shape expects seconds between 0 and 3600
      #|212: a shape is made of attack, hold, decay, sustain and release, got 'lpf'
      #|202: there is no shape 'short'; name one with let short = attack(0.1);
      #|202: a shape in a pattern needs a name: let short = decay(0.1);
      #|202: a step cannot be a signal; write .level(tri) without quotes
      #|211: 'short' is a shape and does not sound; give it to a pattern with .level(short)
      #|215: duplicate pattern 'short'
      #|219: unknown method 'open'
      #|209: .level(...) belongs to the sound before it; choose the sound first, as in .s("triangle").level(...)
      #|206: .level(...) expects a level between 0 and 1, or a shape
      #|201: attack() in a shape expects seconds between 0 and 3600
      #|195: .level(...) expects a level between 0 and 1, or a shape
      #|195: .level(...) expects a level between 0 and 1, or a shape
      #|195: attack() expects seconds between 0 and 3600
      #|195: hold() expects seconds between 0 and 3600
      #|198: release() expects seconds between 0 and 3600
      #|187
    ),
  )
}

///|
test "a name of the text comes before a method of Mini, and only there" {
  let sound = "sound it(pitch, room = 0) { output (0.1 + room) * sine(pitch) * decay(0.2); } "
  let score = "bpm(240); s(\"it\").room(0.4)"
  assert_eq(
    render(sound + score),
    render(
      sound.replace(old="room = 0", new="room = 0.4") + "bpm(240); s(\"it\")",
    ),
  )
  assert_true(
    render(
      "sound it(pitch) { output 0.1 * sine(pitch) * decay(0.2); } " + score,
    ) !=
    render(
      "sound it(pitch) { output 0.1 * sine(pitch) * decay(0.2); } bpm(240); s(\"it\")",
    ),
  )
}

///|
/// Why the score of `text` is refused.
fn refusal(text : String) -> String {
  try render(text) catch {
    error => "\{error}"
  } noraise {
    _ => "accepted"
  }
}

///|
test "what an input cannot be is refused" {
  let sound = "sound it(pitch, fall = 0.3, soft = 1, never = 1) { let a = never; output soft * noise().lpf(900, soft) * decay(fall); } "
  let scores = [
    "s(\"it\").fall(-1)", "s(\"it\").fall(\"0.1 4000\")", "s(\"it\").soft(0)", "s(\"it\").fal(1)",
    "s(\"bd\").fall(1)", "s(\"it\").never(1)", "s(\"it\").fall(0.1, 2)",
  ]
  inspect(
    scores.map(score => refusal(sound + score)).join("\n"),
    content=(
      #|position 128: control 'fall' on instrument 'it' expects a value between 0 and 3600, got -1
      #|position 138: control 'fall' on instrument 'it' expects a value between 0 and 3600, got 4000
      #|position 128: control 'soft' on instrument 'it' expects a value between 0.0001 and 1000, got 0
      #|position 128: unknown method 'fal'
      #|position 128: no control named 'fall' on 'bd'
      #|position 128: unknown method 'never'
      #|position 136: expected ')', got ','
    ),
  )
  inspect(
    [
      "sound it(fall = -1) { output decay(fall); }", "sound it(fall = 1) { output decay(2 * fall); }",
      "sound it(width = 2) { output decay(1) / width; }",
    ]
    .map(mistake)
    .join("\n"),
    content=(
      #|'decay' has to be from 0 to 3600 seconds, not -1 | -1) { output
      #|'decay' has to be a number that stays the same | 2 * fall); }
      #|nothing can be divided by a value that moves | 2) { output 
    ),
  )
}

///|
test "a signal moves the level whatever its shape is" {
  let sound = "sound it(pitch, level = attack(0.05).release(0.2)) { output 0.3 * saw(pitch) * level; } bpm(480); "
  let play = score => render(sound + "note(\"c3 ~ e3 g3\").s(\"it\")\{score}")
  let is_silent = score => power(play(score)) == 0.0
  // What is always 0 is never heard.
  for
    score in [
      ".level(saw.range(0, 0)).level(\"~ 0\")", ".level(\"~ 0\").level(saw.range(0, 0))",
      ".level(saw.range(0, 0)).every(2, level(\"0 ~\"))", ".level(saw.range(0, 0)).level(decay(0.4))",
    ] {
    assert_true(is_silent(score), msg=score)
  }
  // A signal that stays at 1 changes nothing, and the order makes no difference.
  for shape in [".level(decay(0.4))", ".level(\"0.5 ~\")", ".release(0.4)", ""] {
    assert_eq(play(shape + ".level(tri.range(1, 1))"), play(shape), msg=shape)
    assert_eq(
      play(shape + ".level(tri)"),
      play(".level(tri)" + shape),
      msg=shape,
    )
  }
  assert_true(play(".level(tri)") != play(""))
  assert_eq(
    refusal(sound + "s(\"it\").level(tri).s(\"organ\")").contains(
      "choose the sound first",
    ),
    true,
  )
}

///|
test "a time that is too long for a shape is refused, also before the sound is chosen" {
  inspect(
    [
      "note(\"c4\").attack(3601).s(\"organ\")", "note(\"c4\").hold(\"0.1 5000\").s(\"~ organ\")",
      "note(\"c4\").every(2, release(sine.range(5000, 0))).s(\"organ\")", "let a = note(\"c4\").attack(5000); a.s(\"bass organ\")",
      "note(\"c4\").attack(3601).s(\"organ\").attack(\"0.1 ~\")", "note(\"c4\").attack(3601).s(\"organ\").s(\"bass ~\")",
      "note(\"c4\").attack(3601).attack(0.1).s(\"organ\").release(3601)", "note(\"c4\").s(\"organ\").hold(3601).every(2, hold(1))",
      "note(\"c4\").s(\"organ\").release(\"1 3601\").level(\"0.5 ~\")", "song(section(\"a\", 1, s(\"organ\").attack(3601)), part(\"1\", \"a\"))",
    ]
    .map(refusal)
    .join("\n"),
    content=(
      #|position 27: 'organ' takes an attack, a hold and a release of at most 3600 seconds
      #|position 33: 'organ' takes an attack, a hold and a release of at most 3600 seconds
      #|position 53: 'organ' takes an attack, a hold and a release of at most 3600 seconds
      #|position 43: 'organ' takes an attack, a hold and a release of at most 3600 seconds
      #|position 27: 'organ' takes an attack, a hold and a release of at most 3600 seconds
      #|position 27: 'organ' takes an attack, a hold and a release of at most 3600 seconds
      #|position 47: release() expects seconds between 0 and 3600
      #|position 22: hold() expects seconds between 0 and 3600
      #|position 22: release() expects seconds between 0 and 3600
      #|position 32: attack() expects seconds between 0 and 3600
    ),
  )
}

///|
test "a time that is too long for a shape is no mistake where it is not heard" {
  let note = "bpm(480); note(\"c4\")"
  for part in ["attack", "hold", "release"] {
    let long = ".\{part}(3601)"
    for
      (written, heard) in [
        ("\{long}.\{part}(0.01).s(\"organ\")", ".\{part}(0.01).s(\"organ\")"),
        (
          ".s(\"organ\")\{long}.\{part}(\"0.01 0.02\")",
          ".s(\"organ\").\{part}(\"0.01 0.02\")",
        ),
        ("\{long}.s(\"organ(0,8)\")", long),
        ("\{long}.s(\"organ\").s(\"bass\")", "\{long}.s(\"bass\")"),
        (
          ".s(\"organ\")\{long}.level(decay(0.1))",
          ".s(\"organ\").level(decay(0.1))",
        ),
        (
          ".s(\"organ\").\{part}(\"0.01 3601(0,8)\")",
          ".s(\"organ\").\{part}(\"0.01 ~\")",
        ),
        (
          ".s(\"organ\") + s(\"bass\")\{long}",
          ".s(\"organ\") + s(\"bass\")\{long}",
        ),
      ] {
      assert_eq(render(note + written), render(note + heard), msg=written)
    }
  }
  // Nothing plays it.
  assert_eq(
    render("let a = s(\"organ\").attack(3601); bpm(480); s(\"bd\")") catch {
      error => fail("\{error}")
    },
    render("bpm(480); s(\"bd\")"),
  )
}

///|
test "a method that is no input here says what is wrong with it" {
  let own = "sound it(range = 1, bass = 1, every = 1) { output range + bass + every; } "
  for
    score in [
      "chord(\"C\").range(\"C3\")", "chord(\"C\").bass(\"H\")", "chord(\"C\").bass(3)",
      "s(\"organ\").every(2)",
    ] {
    let message = refusal(score)
    let start = message.find(":").unwrap()
    assert_true(
      refusal(own + score).has_suffix(message[start:].to_owned()),
      msg="\{refusal(own + score)} | \{message}",
    )
  }
}

///|
test "a short note lasts as long as its hold" {
  let play = more => render("bpm(480); note(\"c3 ~\").s(\"brass\")\{more}")
  let held = play(".hold(0.1).gate(0)")
  assert_true(power(held) > 0.0)
  assert_eq(play(".hold(0.1).gate(0.001)"), held)
  assert_true(play(".hold(0.1).gate(0.9)") != held)
  // It has no length at all, so it is as one of `.gate(0)`.
  assert_eq(
    power(
      render("bpm(480); s(\"organ\").attack(0).release(0.2).gate(0.000001)"),
    ),
    0.0,
  )
  for shape in ["decay(0.4)", "attack(0.05).decay(0.4)", "0.5"] {
    assert_eq(
      power(render("bpm(480); s(\"organ\").level(\{shape}).gate(0.000001)")),
      0.0,
      msg=shape,
    )
  }
}

///|
test "a hold is over at the same sample as in the shape" {
  let sound = "sound it(level = attack(0.01001).hold(0.00101).decay(0.1).sustain(0.5).release(0)) { output level; } "
  let play = gate => render(sound + "bpm(480); s(\"it\").gate(\{gate})")
  // At 48 kHz they are 481 and 49 samples, and this gate is 530.
  let held = play("0.0220833")
  assert_eq(play("0"), held)
  assert_eq(play("0.000001"), held)
  assert_true(play("0.03") != held)
}
