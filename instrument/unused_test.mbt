// What is wrong in a sound is told when it is written, before anything uses it.

///|
/// Where `text` is wrong, and why.
fn told(text : String) -> (Int32, String)? {
  try {
    ignore(@instrument.read(text, @presets.standard()))
    None
  } catch {
    Mistake(at, why) => Some((at, why))
  }
}

///|
test "a wrong number is told in a sound that nothing uses, as in one that is used" {
  let no_time = "'decay' has to be from 0 to 3600 seconds, not -1"
  let comes_to_0 = "this can come to 0, and nothing can be divided by that; keep it away from 0, as in max(x, 0.01)"
  let not_ago = "a time ago is 0 seconds or more, not -1"
  let by_0 = "nothing can be divided by 0"
  for
    each in [
      // Of a note.
      ("(pitch) { output sine(pitch) * decay(0 - 1); }", "0 - 1);", no_time),
      // Of a sound.
      ("(signal) { output signal * decay(0 - 1); }", "0 - 1);", no_time),
      ("(signal, x) { output signal * (x / 0); }", "0);", by_0),
      (
        "(signal) { output signal.lpf(900, 0); }", "0);", "'q' has to be from 0.0001 to 1000, not 0",
      ),
      ("(signal) { output signal.ago(-1); }", "-1);", not_ago),
      ("(x) { output sine(x) / sine(3); }", "sine(3);", comes_to_0),
      ("(signal) { output signal / sine(3); }", "sine(3);", comes_to_0),
      ("(signal) { output signal / decay(1); }", "decay(1);", comes_to_0),
      (
        "(x) { output tri(x * decay(1).sustain(2)); }", "2));", "'sustain' has to be from 0 to 1, not 2",
      ),
      ("(x) { let y = 0 - 1; output sine(x) * decay(y); }", "0 - 1;", no_time),
      ("(x) { let unheard = 1 / 0; output sine(x); }", "0;", by_0),
      (
        "(x, swell = decay(0 - 1)) { output sine(x) * swell; }", "0 - 1)", no_time,
      ),
      ("(signal) { output signal + 0.5 * self.ago(-1); }", "-1);", not_ago),
    ] {
    let (sound, wrong, expected) = each
    let text = "sound p\{sound}\ns(\"bd\")"
    guard told(text) is Some((at, why)) else { fail("not told: \{sound}") }
    assert_true(text[at:].has_prefix(wrong), msg=sound)
    assert_eq(why, expected, msg=sound)
  }
}

///|
test "a wrong number is told in a sound that only an unused sound calls" {
  let above = "sound shape(x, fall) { output x * decay(fall); }\n"
  let text = above +
    "sound p(signal) { output signal.gain(shape(1, 9999)); } s(\"bd\")"
  guard told(text) is Some((at, why)) else { fail("not told") }
  assert_true(text[at:].has_prefix("9999"))
  assert_eq(why, "'decay' has to be from 0 to 3600 seconds, not 9999")
}

///|
test "what a call can still put right is not told before it" {
  for
    each in [
      ("(signal, x) { output signal / x; }", "sine(pitch).p(2)"),
      // The author of the call gives another number.
      ("(signal, x = 0) { output signal / x; }", "sine(pitch).p(2)"),
      ("(signal, x = 9999) { output signal * decay(x); }", "sine(pitch).p(2)"),
      ("(signal, x) { output signal / max(x, 0.01); }", "sine(pitch).p(2)"),
      ("(signal, x) { output signal / min(x, 5); }", "sine(pitch).p(2)"),
      ("(signal, x) { output signal / (x + sine(3)); }", "sine(pitch).p(2)"),
      ("(signal, x) { output signal / (x.warm(2) + 50); }", "sine(pitch).p(2)"),
      ("(signal, x) { output signal / (x.crush(4) + 50); }", "sine(pitch).p(2)"),
      (
        "(signal, x) { output signal / x.rate(4); }", "sine(pitch).p(2 + sine(3))",
      ),
      (
        "(signal, x) { output signal / (x.rate(4).ago(0.1) + 50); }", "sine(pitch).p(max(2, 1))",
      ),
      (
        "(signal, x) { output signal * decay(x).sustain(x); }", "sine(pitch).p(1)",
      ),
      ("(signal, x) { output signal.lpf(900, x).ago(x); }", "sine(pitch).p(1)"),
      ("(signal, x) { output signal * decay(-x); }", "sine(pitch).p(-1)"),
      // `x / y` is a number that fits, and `1 / y` alone does not.
      (
        "(x) { output x / 0.\{"0".repeat(39)}1; }",
        "sine(pitch) * p(0.\{"0".repeat(39)}1)",
      ),
      ("(x, swell = decay(x)) { output x * swell; }", "sine(pitch) * p(1)"),
    ] {
    let (sound, call) = each
    let sound = "sound p\{sound}\n"
    assert_eq(told(sound + "s(\"bd\")"), None, msg=sound)
    let used = "\{sound}sound q(pitch) { output \{call}; }\ns(\"q\")"
    assert_eq(told(used), None, msg=sound)
  }
}

///|
test "sounds that nothing uses do not make a text too long to calculate" {
  // 2400 calculations each, 24,000 together, and one text may have 16,384 in what plays.
  let long = Array::make(1200, "x").join(" + ")
  let sounds = Array::makei(10, i => "sound p\{i}(x) { output \{long}; }\n").join(
    "",
  )
  assert_eq(told(sounds + "s(\"bd\")"), None)
}

///|
test "what a shape of an input and a sound calculate are each short enough" {
  // `t11` is 12,283 calculations, and one text may have 16,384.
  let towers = Array::makei(12, i => {
    let below = "t\{i - 1}(a)"
    let sum = if i == 0 { "a" } else { "\{below} + \{below}" }
    "sound t\{i}(a) { output \{sum}; }\n"
  }).join("")
  let call = "sound q(pitch) { output p(0.001, decay(1)); }\ns(\"q\")"
  for
    sound in [
      "sound p(x, swell = decay(t11(x))) { output sine(440) * t11(x) * swell; }\n",
      "sound p(x, s1 = decay(t11(x)), s2 = decay(t11(x))) { output sine(440) * s1 * s2; }\n",
    ] {
    assert_eq(told(towers + sound + call), None, msg=sound)
  }
  // Nor does what plays pay for a shape of a sound that nothing uses.
  let unused = "sound u(swell = decay(t11(0.001)), x) { output sine(x) * swell; }\n"
  let long = "sound q(pitch) { output sine(pitch) * t11(0.001) * decay(1); }\ns(\"q\")"
  assert_eq(told(towers + unused + long), None)
}

///|
test "a number of an input is a matter of the call, wherever the input stands" {
  for
    inputs in ["a = 9999, swell = decay(a), x", "x, a = 9999, swell = decay(a)"] {
    let sound = "sound p(\{inputs}) { output sine(x) * swell; }\n"
    assert_eq(told(sound + "s(\"bd\")"), None, msg=inputs)
  }
}

///|
test "a part refuses a number that it cannot take, also from a score" {
  let refused = [
    ("warm(0 - 3)", "'amount' has to be from 0 to 100, not -3"),
    ("warm(500)", "'amount' has to be from 0 to 100, not 500"),
    ("fold(101)", "'amount' has to be from 0 to 100, not 101"),
    ("crush(0)", "'bits' has to be from 1 to 24, not 0"),
    ("crush(25)", "'bits' has to be from 1 to 24, not 25"),
    ("rate(0)", "'hertz' has to be 0.1 or more, not 0"),
    ("lpf(0 - 5)", "'cutoff' has to be 10 or more, not -5"),
    ("hpf(9)", "'cutoff' has to be 10 or more, not 9"),
  ]
  for each in refused {
    let (part, why) = each
    let text = "sound p(pitch) { output saw(pitch).\{part}; }\ns(\"bd\")"
    guard told(text) is Some((at, told)) else { fail("not told: \{part}") }
    assert_eq(told, why, msg=part)
    assert_true(text[at:].has_prefix(part[part.find("(").unwrap() + 1:]))
  }
  // The ends are taken, and so is what moves: the part keeps that within them.
  for
    part in [
      "warm(0)", "warm(100)", "fold(100)", "crush(1)", "crush(24)", "rate(0.1)",
      "rate(96000)", "lpf(10)", "lpf(96000)", "warm(200 * sine(1))", "crush(0 * pitch)",
      "lpf(0 - pitch)",
    ] {
    let text = "sound p(pitch) { output saw(pitch).\{part}; }\ns(\"bd\")"
    assert_true(told(text) is None, msg=part)
  }
  // An input takes what the part does that it goes to.
  let of_score = part => {
    "sound p(pitch, x = 20) { output saw(pitch).\{part}; }\nnote(\"c4\").s(\"p\")"
  }
  for
    each in [
      ("warm(x)", "101", "a value between 0 and 100, got 101"),
      ("crush(x)", "0", "a value between 1 and 24, got 0"),
      ("lpf(x)", "9", "between 10 and"),
      ("rate(x)", "0", "between 0.1 and"),
    ] {
    let (part, given, why) = each
    let told = problem("\{of_score(part)}.x(\{given})")
    assert_true(told.contains(why), msg="\{part}: \{told}")
    assert_eq(problem("\{of_score(part)}.x(20)"), "plays")
  }
}
