///|
test "a part under another name is not said to be the same" {
  let song = part => {
    "song(section(\"a\", 2, s(\"bd*4\").gain(0.4)), section(\"b\", 2, s(\"bd*4\").gain(0.2)), \{part})"
  }
  let lines = change(song("part(\"q\", \"b\")"), song("part(\"p\", \"a\")"))
  assert_true(lines[0].has_prefix("New part q (b) at 0..2, -"))
  assert_true(lines[1].has_prefix("Gone is part p (a) at 0..2, -"))
  assert_true(lines[2].has_prefix("The whole song: 6.0 dB quieter ("))
  assert_eq(lines[3:], [
    "Only in parts that one version has, so not compared: (rest).",
  ])
}

///|
test "a part that starts later is told" {
  let song = at => {
    "song(section(\"a\", 1, s(\"bd\")), section(\"b\", 1, s(\"sd\")), part(\"p\", \"a\"), part(\"q\", \"b\", \{at}))"
  }
  assert_eq(change(song("7/2"), song("1"))[0], "Now 5/2 cycles later: q.")
}

///|
test "what rings after the end is compared" {
  let held = release => {
    "$: note(\"c3\").s(\"organ\").gate(1).release(\{release})"
  }
  let lines = change(held("2"), held("1"))
  assert_true(lines[0].contains("; rings for 2.0 s after its end, was 1.0 s; "))
  assert_true(
    lines[1].has_suffix(
      "its own sound is as before, but rings on in another way.",
    ),
  )
  assert_eq(lines.length(), 2)
  // The line that plays the sound is not edited.
  let reed = release => {
    "sound reed(pitch, envelope = attack(0.04).release(\{release})) { output 0.3 * saw(pitch) * envelope; }\n$: note(\"c3\").s(\"reed\").gate(1)"
  }
  assert_true(
    change(reed("2"), reed("1"))
    .last()
    .unwrap()
    .has_prefix(
      "As before in their parts, but ringing on in another way: note(",
    ),
  )
  // The delay is after the layers, and sounds here only after the end.
  let echo = damping => {
    "delay(0.5, 0.75, 0.6, \{damping}); $: note(\"~ ~ ~ [~ e3]\").s(\"pluck\").delay(0.5)"
  }
  let lines = change(echo("0.9"), echo("0.1"))
  assert_true(lines[0].contains("what differs is "))
  assert_true(lines[2].has_prefix("No layer sounds different by itself."))
}

///|
test "only a shorter pass, or another order of the text, changes no sound" {
  let twice = "$: note(\"c4 e4\").s(\"pluck\").room(0.5)\n"
  // The other notes come in the fourth cycle.
  let longer = "$: note(\"c4 e4\").s(\"pluck\").room(0.5).every(4, rev())\n"
  assert_true(
    change("\{kick}\{twice}", "\{kick}\{twice}\{longer}")
    .iter()
    .any(line => line.has_prefix("Gone: ")),
  )
  let pad = "$: note(\"c3 e3\").s(\"pad\").room(0.4)\n"
  assert_eq(
    change("\{pad}\{twice}\{kick}", "\{kick}\{pad}\{twice}")[0],
    "The whole pattern sounds the same, sample for sample.",
  )
  // Both end with the same ring, though the old version plays on alone.
  let four = "$: note(\"c4 e4 c4 g4\").slow(2).s(\"pluck\").room(0.5)\n"
  let two = "$: note(\"c4 e4\").s(\"pluck\").room(0.5)\n"
  assert_eq(
    change(two, four)[2],
    "The whole pattern sounds the same, sample for sample, in these cycles.",
  )
}

///|
test "a line that only names a renamed let is the same line" {
  let score = name => {
    "let \{name} = note(\"c4\"); let low = \{name}.slow(2); let same = \{name}; stack(\{name}, low, same)"
  }
  assert_eq(pairs(score("seed"), score("motif")), ["0<0", "1<1", "2<2", "3<3"])
}

///|
test "what is not edited is told from a noticeable change on" {
  // A sound is in no layer, so no layer is edited.
  let text = (gain, cutoff, wave) => {
    "sound reed(pitch) { output \{gain} * \{wave}(pitch).lpf(\{cutoff}); }\n$: note(\"c4 e4\").s(\"reed\")\n"
  }
  let old = text("0.3", "900", "saw")
  let told = (gain, cutoff, wave) => {
    change(text(gain, cutoff, wave), old).last().unwrap()
  }
  let kept = "Nearly as before, with changes too small to tell: "
  assert_true(told("0.31", "900", "saw").has_prefix(kept))
  assert_true(told("0.33", "900", "saw").contains("0.8 dB louder"))
  assert_true(told("0.3", "905", "saw").has_prefix(kept))
  assert_true(told("0.3", "1400", "saw").contains("): brighter, "))
  assert_true(told("0.3", "900", "square").contains("what differs is "))
  // Nor is a let where a section uses it in another way.
  let song = room => {
    "let mel = note(\"c4 e4\"); song(section(\"a\", 1, mel.room(\{room})), part(\"p\", \"a\"))"
  }
  assert_eq(
    change(song("0.36"), song("0.3")).last(),
    Some("mel (line 1): room 0.36, was 0.30."),
  )
  assert_true(
    change(song("0.33"), song("0.3")).last().unwrap().has_prefix("\{kept}mel"),
  )
}

///|
test "what rings between parts is compared, or said not to be" {
  let song = (release, at) => {
    "let pad = note(\"c3\").s(\"organ\").gate(1).release(\{release}); song(section(\"a\", 1, pad), section(\"b\", 1, s(\"bd\")), part(\"p\", \"a\"), part(\"q\", \"b\", \{at}))"
  }
  // It ends before q starts.
  let lines = change(song("2", 3), song("1", 3))
  assert_true(lines[0].has_prefix("The whole song: "))
  assert_true(
    lines.contains(
      "pad (line 1, edited): its own sound is as before, but rings on in another way.",
    ),
  )
  let lines = change(song("2", 4), song("1", 3))
  assert_true(
    lines.contains(
      "pad (line 1, edited): its own sound is as before, sample for sample, as far as that can be compared.",
    ),
  )
}

///|
test "a layer is as bright as before wherever its part has moved" {
  let song = parts => {
    "bpm(137); let click = s(\"hh ~ bd ~\"); song(section(\"a\", 1, click), section(\"b\", 1, silence()), \{parts})"
  }
  let brightness = parts => {
    Job(loaded(song(parts))).play().layers[0].brightness.unwrap()
  }
  let first = brightness("part(\"p\", \"a\")")
  for at in ["1/7", "1/3", "5/8"] {
    let later = brightness("part(\"p\", \"a\", \{at})")
    assert_true((later / first - 1.0).abs() < 0.005)
  }
}

///|
test "a layer is compared only over the parts that both versions have" {
  let song = more => {
    "let mel = note(\"c4 e4\").s(\"pad\"); song(section(\"a\", 1, mel.lpf(300).room(0.1)), section(\"b\", 1, mel.room(0.8)), part(\"p\", \"a\")\{more})"
  }
  let more = ", part(\"q\", \"b\")"
  for pair in [("", more), (more, "")] {
    assert_eq(
      change(song(pair.0), song(pair.1)).last(),
      Some(
        "As before, sample for sample, as far as that can be compared: mel (line 1).",
      ),
    )
  }
}

///|
test "a part that moved does not hide what differs in one that did not" {
  let song = (cutoff, at) => {
    "let mel = note(\"c4 e4\").s(\"pluck\").hpf(\{cutoff}); song(section(\"a\", 1, mel), section(\"b\", 1, mel), part(\"p\", \"a\"), part(\"q\", \"b\", \{at}))"
  }
  let lines = change(song(60, 3), song(20, 1))
  assert_true(
    lines[lines.length() - 1].contains(
      "apart from the level, what differs in p is ",
    ),
  )
  assert_eq(
    change(song(20, 3), song(20, 1)).last(),
    Some(
      "As before, sample for sample, as far as that can be compared: mel (line 1).",
    ),
  )
}

///|
test "a send counts where its note starts, also in the middle of a block" {
  // At this tempo the parts do not start with a block.
  let song = more => {
    "bpm(133); let mel = s(\"bd ~ ~ ~\").gain(0.5); song(section(\"a\", 1, mel.room(0.1)), section(\"b\", 1, mel.gain(4).room(0.9)), part(\"p\", \"a\")\{more})"
  }
  assert_eq(
    change(song(", part(\"q\", \"b\")"), song("")).last(),
    Some(
      "As before, sample for sample, as far as that can be compared: mel (line 1).",
    ),
  )
}
