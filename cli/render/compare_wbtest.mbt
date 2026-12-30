///|
fn comparison(
  new : String,
  old : String,
  range? : @time.Span,
) -> Comparison raise {
  Job(loaded(new), range?).compare(loaded(old))
}

///|
/// What is said of the change, without the two lines that explain it.
fn change(
  new : String,
  old : String,
  range? : @time.Span,
) -> Array[String] raise {
  let (_, compared) = comparison(new, old, range?).play()
  let lines = compared.to_lines()
  assert_eq(lines[0], "Compared with the old version:")
  lines
  .iter()
  .drop(1)
  .filter(line => {
    line != "" &&
    !line.has_prefix("Layers are compared before") &&
    !line.has_prefix("What differs is the new")
  })
  .collect()
}

///|
fn layers_of(text : String) -> ArrayView[@mini.ScoreLayer] raise {
  accepted(text).info.layers()[:]
}

///|
/// Each layer of the new version with its old one, `*` for an edited one.
fn pairs(new : String, old : String) -> Array[String] raise {
  let new = layers_of(new)
  let old = layers_of(old)
  pair_layers(new, old).map(pair => {
    match pair {
      Both(new=i, old=j, edited~) => "\{i}<\{j}\{if edited { "*" } else { "" }}"
      New(i) => "\{i}<"
      Gone(j) => "<\{j}"
    }
  })
}

///|
let bass : String = "$: note(\"c2 c2 eb2 g1\").s(\"bass\").gain(0.3)\n"

///|
let hats : String = "$: s(\"hh*8\").gain(0.1)\n"

///|
let kick : String = "$: s(\"bd*4\").gain(0.5)\n"

///|
test "a line is the same wherever it moved, and an edited one keeps its order" {
  let old = "\{kick}\{hats}\{bass}"
  assert_eq(pairs(old, old), ["0<0", "1<1", "2<2"])
  assert_eq(pairs("\{bass}\{kick}\{hats}", old), ["0<2", "1<0", "2<1"])
  // Edited, with another before it.
  let louder = "$: s(\"hh*16\").gain(0.2)\n"
  let clap = "$: s(\"~ cp\")\n"
  assert_eq(pairs("\{kick}\{clap}\{louder}\{bass}", old), [
    "0<0", "1<", "2<1*", "3<2",
  ])
  // Nothing in common with what is gone.
  assert_eq(pairs("\{kick}\{clap}\{hats}", old), ["0<0", "1<", "2<1", "<2"])
  // Two of the same.
  assert_eq(pairs("\{hats}\{hats}\{kick}", "\{hats}\{kick}"), [
    "0<0", "1<", "2<1",
  ])
}

///|
test "a let is what its name says, or else its code" {
  let song = (lets, body) => {
    "\{lets} song(section(\"a\", 1, \{body}), part(\"p\", \"a\"))"
  }
  let old = song(
    "let mel = note(\"c4 e4\"); let low = mel.slow(2);", "mel + low",
  )
  // Another code under the same name.
  assert_eq(
    pairs(
      song(
        "let mel = s(\"bd*4\").room(0.9); let low = mel.slow(2);", "mel + low",
      ),
      old,
    ),
    ["0<0*", "1<1"],
  )
  // Another name for the same code edits nothing, also not where it is used.
  assert_eq(
    pairs(
      song("let tune = note(\"c4 e4\"); let low = tune.slow(2);", "tune + low"),
      old,
    ),
    ["0<0", "1<1"],
  )
  // Neither do a comment and spaces, unlike what is in quotes.
  assert_eq(
    pairs(
      song(
        "let mel = /* a; b */ note(\"c4 e4\")  ; // the tune\n let low = mel.slow(3);",
        "mel + low",
      ),
      old,
    ),
    ["0<0", "1<1*"],
  )
  // A line that became a let.
  assert_eq(
    pairs("let hat = s(\"hh*8\").gain(0.1); \{kick}$: hat", "\{hats}\{kick}"),
    ["0<0", "1<1"],
  )
  // The notes outside every let have no code to compare.
  assert_eq(pairs(song("", "s(\"bd\")"), song("", "s(\"hh\")")), ["0<0"])
}

///|
test "likeness is the share of both that is in the same order" {
  assert_eq(likeness("", ""), 1.0)
  assert_eq(likeness("abc", ""), 0.0)
  assert_eq(likeness("abc", "abc"), 1.0)
  // "acd" is in both: 2 * 3 / (4 + 4).
  assert_eq(likeness("abcd", "acde"), 0.75)
  assert_eq(likeness("ab", "ba"), 0.5)
}

///|
test "the same score sounds the same" {
  let text = "\{kick}\{bass}$: note(\"c4 e4\").s(\"pad\").room(0.5).duck(0.5)"
  let (rendering, compared) = comparison(text, text).play(log=true)
  let alone = Job(loaded(text)).play(log=true)
  // The report of the new version is the one it has alone.
  assert_eq(rendering.to_lines(), alone.to_lines())
  assert_eq(rendering.whole.onsets, alone.whole.onsets)
  assert_true(rendering.whole.samples == alone.whole.samples)
  let lines = compared.to_lines()
  assert_eq(lines[2:], [
    "The whole pattern sounds the same, sample for sample.", "", "As before, sample for sample: s(\"bd*4\").gain(0.5) (line 1), note(\"c2 c2 eb2 g1\").s(\"bas… (line 2), note(\"c4 e4\").s(\"pad\").room… (line 3).",
  ])
}

///|
test "a smaller change than the report shows is still told of an edited line" {
  // 0.15 of 0.3 is 6.0 dB, 0.31 is 0.28 dB, and 0.3005 is 0.01 dB.
  let line = gain => "$: note(\"c2 c2 eb2 g1\").s(\"bass\").gain(\{gain})\n"
  let lines = change("\{kick}\{line("0.15")}", "\{kick}\{line("0.3")}")
  assert_true(
    lines[1].contains("(line 2, edited): 6.0 dB quieter; ") &&
    lines[1].has_suffix(" dB below the mix."),
  )
  assert_eq(
    lines[2],
    "As before, sample for sample: s(\"bd*4\").gain(0.5) (line 1).",
  )
  let lines = change("\{kick}\{line("0.31")}", "\{kick}\{line("0.3")}")
  assert_true(lines[1].contains("edited): 0.3 dB louder; "))
  let lines = change("\{kick}\{line("0.3005")}", "\{kick}\{line("0.3")}")
  assert_true(
    lines[1].has_suffix(
      "edited): its own sound is as before, by every measure here.",
    ),
  )
}

///|
test "other notes are told by their place" {
  let old = "$: note(\"c4 e4 g4 e4\").s(\"pluck\")"
  let facts = (new, old) => {
    let line = change(new, old).iter().find_first(l => l.contains("edited"))
    line.unwrap()
  }
  assert_true(
    facts("$: note(\"c4 f4 g4 f4\").s(\"pluck\")", old).contains(
      "F4 instead of E4 at 1/4 and 3/4",
    ),
  )
  assert_true(
    facts("$: note(\"c4 e4 g4 ~\").s(\"pluck\")", old).contains(
      "3 notes, was 4; no E4 at 3/4",
    ),
  )
  assert_true(
    facts("$: note(\"c4 e4 g4 [e4 b4]\").s(\"pluck\")", old).contains(
      "5 notes, was 4; also B4 at 7/8",
    ),
  )
  assert_true(
    facts("$: note(\"c3 e3 g3 e3\").s(\"pluck\")", old).contains(
      "every note 12 semitones lower",
    ),
  )
  assert_true(
    facts("$: note(\"c4 e4 g4 e4\").s(\"organ\")", old).contains(
      "organ instead of pluck in every note",
    ),
  )
  assert_true(
    facts("$: s(\"bd ~ sd sd\")", "$: s(\"bd ~ sd ~\")").contains(
      "also sd at 3/4",
    ),
  )
  assert_true(
    facts("$: s(\"bd ~ bd sd\")", "$: s(\"bd ~ sd ~\")").contains(
      "bd instead of sd at 1/2",
    ),
  )
  assert_true(
    facts("$: note(\"c4 e4 g4 e4\").s(\"pluck\").pan(\"-1 0 0 1\")", old).contains(
      "pan from -1 to 1, was 0",
    ),
  )
}

///|
test "what a layer does to others is told of them" {
  let pad = "$: note(\"c3\").s(\"pad\").gain(0.3).duck(1)\n"
  let lines = change("\{pad}$: s(\"bd\")\n", "\{pad}$: s(\"bd*4\")\n")
  guard lines is [_, first, second] else { fail("expected three lines") }
  // It is not edited, and heard more with fewer kicks.
  assert_true(first.has_prefix("note(\"c3\").s(\"pad\").gain(0.… (line 1): "))
  assert_true(first.contains(" dB louder; "))
  assert_true(second.contains("no bd at 1/4, 1/2 and 3/4"))
}

///|
test "a change after the layers is not lost" {
  let echo = level => {
    "sound echo(signal, time, level) { output signal + level * self.ago(time); }\n$: note(\"c4 ~ ~ ~\").s(\"pluck\").echo(0.1, \{level})\n"
  }
  let lines = change(echo("0.8"), echo("0.3"))
  assert_eq(lines.length(), 3)
  assert_true(lines[0].contains("what differs is "))
  assert_true(
    lines[1].has_suffix("its own sound is as before, sample for sample."),
  )
  assert_eq(
    lines[2],
    "No layer sounds different by itself. The change comes after them, from effects, room, delay or master.",
  )
  let master = change("master(0.05, 0.9); \{kick}", kick)
  assert_true(master.contains(lines[2]))
  // The room is of the layer, though its own sound is the same.
  let room = change("$: s(\"cp\").room(0.6)", "$: s(\"cp\").room(0.3)")
  assert_true(room[1].has_suffix("): room 0.60, was 0.30."))
  assert_eq(room.length(), 2)
}

///|
test "an old version is played at the tempo of the new one, also from the middle" {
  let song = bpm => {
    "bpm(\{bpm}); delay(0.5, 0.75, 0.6); song(section(\"a\", 2, note(\"c3\").s(\"pad\").slow(4).delay(0.5)), section(\"b\", 3, s(\"bd hh\").delay(0.3)), part(\"p\", \"a\"), part(\"q\", \"b\"))"
  }
  let said = "The tempo is 200 bpm, was 137. Here the old version is played at 200 bpm too."
  let whole = change(song(200), song(137))
  assert_eq(whole[:2], [
    said, "The whole song sounds the same, sample for sample.",
  ])
  let range = change(song(200), song(137), range=cycles((3, 1), (5, 1)))
  assert_eq(range[:2], [said, "All played sounds the same, sample for sample."])
}

///|
test "sounds are only subtracted where nothing moved" {
  // At this tempo a cycle is not a whole number of frames.
  let song = (middle, gain) => {
    "bpm(137); let pad = note(\"c3 e3\").s(\"pad\"); let hat = s(\"hh*4\"); song(section(\"a\", 1, pad), section(\"b\", 1, stack(pad, hat.gain(\{gain}))), part(\"p\", \"a\"), \{middle} part(\"q\", \"b\"))"
  }
  let lines = change(song("part(\"new\", \"a\"),", "0.5"), song("", "0.25"))
  assert_true(
    lines[0].has_prefix("New part new (a) at 1..2, -") &&
    lines[0].has_suffix(" dB with pad."),
  )
  assert_eq(lines[1], "Now 1 cycle later: q.")
  assert_false(lines[2].contains("what differs"))
  assert_true(lines.contains("The same, sample for sample: p."))
  assert_true(
    lines
    .iter()
    .any(line => line.has_prefix("hat (line 1): 6.0 dB louder in q; ")),
  )
  assert_eq(
    lines.last(),
    Some(
      "As before, sample for sample, as far as that can be compared: pad (line 1).",
    ),
  )
  // The other way round, and with another length.
  let lines = change(song("", "0.5"), song("part(\"new\", \"a\"),", "0.5"))
  assert_true(lines[0].has_prefix("Gone is part new (a) at 1..2, -"))
  assert_eq(lines[1], "Now 1 cycle earlier: q.")
}

///|
test "parts are told apart by their name" {
  let song = (first, parts) => {
    "bpm(480); let hat = s(\"hh*4\"); let low = note(\"c2\").s(\"bass\"); song(section(\"a\", \{first}), section(\"b\", 1, low), \{parts})"
  }
  let old = song(
    "1, hat", "part(\"p\", \"a\"), part(\"q\", \"b\"), part(\"r\", \"a\")",
  )
  let lines = change(
    song(
      "2, hat + low", "part(\"q\", \"b\"), part(\"p\", \"a\"), part(\"r\", \"b\")",
    ),
    old,
  )
  assert_eq(lines[:4], [
    "p lasts 2 cycles, was 1.", "r plays b, was a.", "Now 1 cycle earlier: q.", "Now 1 cycle later: p, r.",
  ])
  assert_true(
    lines.iter().any(l => l.has_prefix("hat (line 1): no longer in r")),
  )
  assert_true(
    lines.iter().any(l => l.has_prefix("low (line 1): now also in p, r")),
  )
}

///|
test "a pattern is compared in the cycles of the new one" {
  let two = "$: note(\"c4 e4\").slow(2).s(\"pluck\")"
  let four = "$: note(\"c4 e4 g4 a4\").slow(4).s(\"pluck\")"
  let lines = change(four, two)
  assert_eq(
    lines[0],
    "The score repeats every 4 cycles. The old version repeats every 2 cycles.",
  )
  assert_true(lines[2].contains("G4 instead of C4 at 0; A4 instead of E4 at 0"))
  let lines = change(two, four)
  assert_eq(
    lines[1],
    "What the old version plays after cycle 2 is not compared.",
  )
  assert_true(
    lines.last().unwrap().has_suffix("sample for sample, in these cycles."),
  )
}

///|
test "a pattern and a song are not compared" {
  let song = "let hat = s(\"hh*4\"); song(section(\"a\", 1, hat), part(\"p\", \"a\"))"
  for pair in [(song, kick), (kick, song)] {
    let refused = try comparison(pair.0, pair.1) catch {
      error => error is SongAndPattern
    } noraise {
      _ => false
    }
    assert_true(refused)
  }
}

///|
test "a range is refused when it holds other parts of the old version" {
  let song = middle => {
    "song(section(\"a\", 2, s(\"bd\")), part(\"p\", \"a\"), \{middle} part(\"q\", \"a\"))"
  }
  try
    comparison(
      song("part(\"new\", \"a\"),"),
      song(""),
      range=cycles((2, 1), (4, 1)),
    )
  catch {
    error =>
      assert_eq(
        "\{error}",
        "these cycles hold new now and q in the old version: choose cycles that hold the same in both, or leave out --cycles",
      )
  } noraise {
    _ => fail("the parts are others")
  }
  try
    comparison(
      song("part(\"new\", \"a\"),"),
      song(""),
      range=cycles((4, 1), (6, 1)),
    )
  catch {
    error =>
      assert_eq("\{error}", "in the old version: the song has only 4 cycles")
  } noraise {
    _ => fail("the old version is shorter")
  }
}

///|
test "a range is refused when it cuts a part in another place" {
  let song = length => {
    "let k = s(\"bd*4\"); let h = s(\"hh*8\"); song(section(\"a\", \{length}, k), section(\"b\", 4, h), part(\"p\", \"a\"), part(\"q\", \"b\"))"
  }
  let error = try
    comparison(song(4), song(2), range=cycles((0, 1), (5, 1)))
  catch {
    error => "\{error}"
  } noraise {
    _ => fail("q is cut after 1 cycle and after 3")
  }
  assert_true(
    error.has_prefix(
      "these cycles hold p, cycles 0..1 of q now and p, cycles 0..3 of q in the old version",
    ),
  )
  // The length that is told is that of the part, not of what the range holds.
  let lines = change(song(4), song(2), range=cycles((0, 1), (2, 1)))
  assert_eq(lines[:2], [
    "p lasts 4 cycles, was 2.", "All played sounds the same, sample for sample.",
  ])
}

///|
test "a ring from before the range is told of its layer" {
  let song = gain => {
    "let pad = note(\"c3\").s(\"organ\").gate(1).release(3).gain(\{gain}); let h = s(\"hh*8\").gain(0.2); song(section(\"a\", 1, pad), section(\"b\", 2, h), part(\"p\", \"a\"), part(\"q\", \"b\"))"
  }
  let range = cycles((1, 1), (3, 1))
  let lines = change(song("0.5"), song("0.25"), range~)
  assert_true(
    lines.contains("pad (line 1, edited): only rings on here, in another way."),
  )
  assert_false(lines.iter().any(line => line.has_prefix("No layer sounds")))
  let silent = "let pad = note(\"c3\").s(\"pluck\").gain(0); song(section(\"a\", 1, pad), section(\"b\", 1, s(\"hh\")), part(\"p\", \"a\"), part(\"q\", \"b\"))"
  assert_true(
    change(
      silent.replace(old="gain(0)", new="gain(0).pan(1)"),
      silent,
      range=cycles((1, 1), (2, 1)),
    ).contains("pad (line 1, edited): not played here."),
  )
}

///|
test "a small change outside every let is told, but not called an edit" {
  let song = gain => {
    "song(section(\"a\", 2, s(\"bd*4\").gain(\{gain})), part(\"p\", \"a\"))"
  }
  assert_eq(
    change(song("0.41"), song("0.40")).last(),
    Some("(rest): 0.2 dB louder in p; as loud as the mix there."),
  )
}

///|
test "added notes count for where the notes are heard" {
  let old = "$: note(\"c4 e4\").s(\"pluck\")"
  assert_true(
    change("\{old}.jux(rev())", old)[1].contains("pan from -1 to 1, was 0"),
  )
}

///|
test "the same is said of these cycles when the repeats do not meet" {
  let pattern = (notes, cycles) => {
    "$: note(\"\{notes}\").slow(\{cycles}).s(\"pluck\")"
  }
  let lines = change(pattern("c4 e4 c4", 3), pattern("c4 e4", 2))
  assert_eq(
    lines[1],
    "The whole pattern sounds the same, sample for sample, in these cycles.",
  )
  // Two passes of the old one.
  let lines = change(pattern("c4 e4 c4 e4", 4), pattern("c4 e4", 2))
  assert_eq(lines[1], "The whole pattern sounds the same, sample for sample.")
}
