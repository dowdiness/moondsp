///|
fn chord_step_pitches(
  source : String,
  cycles~ : Int32 = 1,
) -> Array[Array[Int32]] raise {
  let phrase = @mini.parse(source)
  let by_onset : Map[Int64, Array[Int32]] = Map([])
  let onsets : Array[Int64] = []
  let events = phrase.events(
    during=@time.Span(
      @time.Rational(0L, 1L),
      @time.Rational(cycles.to_int64(), 1L),
    ),
  )
  for ev in events {
    let key = ev.part.start.numerator * 1000000L / ev.part.start.denominator
    let pitch = ev.value.note.pitch.to_int()
    match by_onset.get(key) {
      Some(arr) => arr.push(pitch)
      None => {
        by_onset[key] = [pitch]
        onsets.push(key)
      }
    }
  }
  onsets.sort()
  onsets.map(k => {
    let arr = by_onset.get(k).unwrap()
    arr.sort()
    arr
  })
}

///|
fn mini_compile_error(source : String) -> String? {
  try @mini.parse(source) catch {
    err => Some(err.to_string())
  } noraise {
    _ => None
  }
}

///|
test "mini voicing: unconstrained chord preserves default realization" {
  let pitches = chord_step_pitches("chord(\"Cm9 Bmaj9\")")
  // Default octave 4: C4=60, Eb4=63, G4=67, Bb4=70, D5=74; B4=71..
  @debug.assert_eq(pitches, [[60, 63, 67, 70, 74], [71, 75, 78, 82, 85]])
}

///|
test "mini voicing: Cm9 -> Bmaj9 center-anchored voiceLead in C3..D5" {
  let pitches = chord_step_pitches(
    "chord(\"Cm9 Bmaj9\").range(\"C3 D5\").voiceLead()",
  )
  @debug.assert_eq(pitches, [[58, 60, 62, 63, 67], [58, 59, 61, 63, 66]])
}

///|
test "mini voicing: explicit start chord with voiceLead reproduces 3-semitone motion" {
  let pitches = chord_step_pitches(
    "chord(\"{Eb3,G3,Bb3,C4,D4} Bmaj9\").range(\"C3 D5\").voiceLead()",
  )
  @debug.assert_eq(pitches, [[51, 55, 58, 60, 62], [51, 54, 58, 59, 61]])
}

///|
test "mini voicing: D-top-note progression locks top pitch to D4" {
  let pitches = chord_step_pitches(
    "chord(\"Cm9 Abmaj7#11 Ebmaj7 Fm6\").range(\"C3 D5\").top(\"D4\").voiceLead()",
  )
  @debug.assert_eq(pitches, [
    [51, 55, 58, 60, 62],
    [51, 55, 56, 60, 62],
    [51, 55, 58, 62],
    [53, 56, 60, 62],
  ])
}

///|
test "mini voicing: let binding preserves harmony for A/B comparison" {
  let src =
    #|let prog = chord("Cm9 Bmaj9");
    #|$: prog.range("C3 D5").voiceLead()
    #|$: prog.range("C2 C5").spacing("drop2").voiceLead("common")
  let pat = @mini.parse(src)
  assert_true(pat.events().length() > 0)

  let close_pitches = chord_step_pitches(
    "let prog = chord(\"Cm9 Bmaj9\");\nprog.range(\"C3 D5\").voiceLead()",
  )
  let drop2_pitches = chord_step_pitches(
    "let prog = chord(\"Cm9 Bmaj9\");\nprog.range(\"C2 C5\").spacing(\"drop2\").voiceLead(\"common\")",
  )
  assert_true(close_pitches != drop2_pitches)
}

///|
test "mini voicing: time transforms apply after voicing planning" {
  let fwd = chord_step_pitches(
    "chord(\"Cm9 Bmaj9\").range(\"C3 D5\").voiceLead()",
  )
  let rev = chord_step_pitches(
    "chord(\"Cm9 Bmaj9\").range(\"C3 D5\").voiceLead().rev()",
  )
  @debug.assert_eq(rev, [fwd[1], fwd[0]])
}

///|
test "mini voicing: rejects chord ops that do not come right after a chord or another chord op" {
  for
    case in [
      ("chord(\"Cm9 Bmaj9\").slow(4).", "voiceLead()"),
      ("chord(\"Cm9 Bmaj9\").gain(0.5).", "voiceLead()"),
      ("stack(chord(\"Cm9 Bmaj9\")).", "voiceLead()"),
      ("note(\"C4 E4\").", "voiceLead()"),
      ("s(\"bd sd\").", "range(\"C3 D5\")"),
    ] {
    let (receiver, called) = case
    let source = receiver + called
    let problem = try @mini.parse(source) catch {
      problem => Some(problem)
    } noraise {
      _ => None
    }
    guard problem is Some(Answered(at, message, _)) else { fail(source) }
    assert_eq(source[at:].to_owned(), called)
    assert_eq(
      message, "a chord voicing method must come right after chord(...) or another voicing method",
    )
  }
  assert_true(
    mini_compile_error("chord(\"Cm9 Bmaj9\").range(\"C3 D5\").range(\"C2 C5\")")
    is Some(_),
  )
}

///|
test "mini voicing: rejects explicit octave, group repeat/euclid, parallel inner group, and slash bass conflict" {
  assert_true(
    mini_compile_error("chord(\"Cm94 Bmaj9\").range(\"C3 D5\")") is Some(_),
  )
  assert_true(
    mini_compile_error("chord(\"[Cm9 Bmaj9]*2\").voiceLead()") is Some(_),
  )
  assert_true(
    mini_compile_error("chord(\"[Cm9 Bmaj9](3,8)\").voiceLead()") is Some(_),
  )
  assert_true(
    mini_compile_error("chord(\"[Cm9 Bmaj9, Em9 Fm9]\").voiceLead()") is Some(_),
  )
  assert_true(mini_compile_error("chord(\"Cm9/G\").bass(\"root\")") is Some(_))
  assert_true(
    mini_compile_error("chord(\"{C3,Eb3,G3,Bb3,D4}\").bass(\"root\")")
    is Some(_),
  )
}

///|
test "mini voicing: methods_after reflects chord voicing availability" {
  let after_chord = @mini.methods_after("chord(\"Cm9 Bmaj9\")").map(c => c.name)
  assert_true(after_chord.contains("voiceLead"))
  assert_true(after_chord.contains("range"))
  assert_true(after_chord.contains("spacing"))
  assert_true(after_chord.contains("top"))
  assert_true(after_chord.contains("bass"))

  let after_range = @mini.methods_after("chord(\"Cm9 Bmaj9\").range(\"C3 D5\")").map(c => {
      c.name
    },
  )
  assert_false(after_range.contains("range"))
  assert_true(after_range.contains("voiceLead"))

  let after_slow = @mini.methods_after("chord(\"Cm9 Bmaj9\").slow(4)").map(c => {
    c.name
  })
  assert_false(after_slow.contains("voiceLead"))
  assert_false(after_slow.contains("range"))

  let after_note = @mini.methods_after("note(\"C4\")").map(c => c.name)
  assert_false(after_note.contains("voiceLead"))
}

///|
test "mini voicing: live projection preserves authored harmony tokens" {
  let projected = @mini.project_notation("chord", "Cm9 Bmaj9").stringify()
  assert_true(projected.contains("Cm9"))
  assert_true(projected.contains("Bmaj9"))
}

///|
test "mini voicing: each layer of chords is led by itself, and its chords stay in their places" {
  let voiced = "range(\"C3 C5\").voiceLead()"
  let notes = (score : String) => {
    let program = compiled_repeat_program(score)
    heard_in(program, 0L).copy()
  }
  let sorted = (notes : Array[String]) => {
    notes.sort()
    notes
  }
  let together = sorted(notes("chord(\"C G, Am [F E] Dm\").\{voiced}"))
  let apart = sorted(
    notes("chord(\"C G\").\{voiced} + chord(\"Am [F E] Dm\").\{voiced}"),
  )
  assert_eq(together, apart)
}

///|
test "mini arp & bassline: Cm9 -> Bmaj9 shares voice-led progression while bassline tracks harmonic roots" {
  let src_pad = "let prog = chord(\"Cm9 Bmaj9\").range(\"C3 D5\").voiceLead(); prog"
  let src_arp = "let prog = chord(\"Cm9 Bmaj9\").range(\"C3 D5\").voiceLead(); prog.arp(\"0 1 2 3\")"
  let src_bass = "let prog = chord(\"Cm9 Bmaj9\").range(\"C3 D5\").voiceLead(); prog.bassline(\"E1 G2\")"

  let pad = chord_step_pitches(src_pad)
  // Cm9 is voiced [58(Bb3), 60(C4), 62(D4), 63(Eb4), 67(G4)] — lowest voicing note is Bb3,
  // while harmonic root is C.
  @debug.assert_eq(pad, [[58, 60, 62, 63, 67], [58, 59, 61, 63, 66]])

  let arp = chord_step_pitches(src_arp)
  @debug.assert_eq(arp, [[58], [60], [62], [63], [58], [59], [61], [63]])

  let bass = chord_step_pitches(src_bass)
  // Bassline tracks harmonic roots C2 (36) -> B1 (35), not the inverted Bb3 bottom.
  @debug.assert_eq(bass, [[36], [35]])
}

///|
test "mini arp & bassline: slash cliché C C/B Am Am/G with rootless upper voicing and smooth bassline" {
  let src =
    #|let prog = chord("C C/B Am Am/G").range("E3 G4").rootless().voiceLead();
    #|$: prog.s("pad")
    #|$: prog.bassline("E1 G2").s("bass")
  let pat = @mini.parse(src)
  assert_true(pat.events().length() > 0)

  let bass = chord_step_pitches("chord(\"C C/B Am Am/G\").bassline(\"E1 G2\")")
  @debug.assert_eq(bass, [[36], [35], [33], [31]])
}

///|
test "mini arp: mixed 3-note and 5-note chords wrap by octave and support default ascending arp()" {
  // Default C4 triad [60, 64, 67], Cm9 [60, 63, 67, 70, 74]
  let wrapped = chord_step_pitches("chord(\"C Cm9\").arp(\"0 1 2 3\")")
  @debug.assert_eq(wrapped, [[60], [64], [67], [72], [60], [63], [67], [70]])

  let neg = chord_step_pitches("chord(\"C\").arp(\"-1 0 1 2\")")
  @debug.assert_eq(neg, [[55], [60], [64], [67]])

  let bare = chord_step_pitches("chord(\"C Cm9\").arp()")
  @debug.assert_eq(bare, [[60], [64], [67], [60], [63], [67], [70], [74]])
}

///|
test "mini arp & bassline: preserves weights (@3), rests (~), struct(), and <...> alternation" {
  let with_rest = chord_step_pitches("chord(\"C ~ Am\").bassline(\"E1 G2\")")
  @debug.assert_eq(with_rest, [[36], [33]])

  let arp_rest = chord_step_pitches("chord(\"C ~ Am\").arp(\"0 1\")")
  @debug.assert_eq(arp_rest, [[60], [64], [69], [72]])

  // Alternating <Cm9 Bmaj9> over 2 cycles
  let alt_bass = chord_step_pitches(
    "chord(\"<Cm9 Bmaj9>\").bassline(\"E1 G2\")",
    cycles=2,
  )
  @debug.assert_eq(alt_bass, [[36], [35]])

  // Weighted C@3 Am preserves 3:1 duration ratio
  let weighted_events = @mini.parse("chord(\"C@3 Am\").bassline(\"E1 G2\")").events()
  assert_eq(weighted_events.length(), 2)
  assert_eq(weighted_events[0].part.start, @time.Rational(0L, 1L))
  assert_eq(weighted_events[1].part.start, @time.Rational(3L, 4L))

  // Composes cleanly with .struct(...)
  let structured = chord_step_pitches(
    "chord(\"C Am\").arp(\"0 1 2 3\").struct(\"t ~ t t\")",
  )
  assert_eq(structured.length(), 3)
}

///|
test "mini transpose sync: prog.transpose(n) stays Harmony and shifts chords, arp, and bassline equally" {
  let base_chords = chord_step_pitches(
    "let p = chord(\"Cm9 Bmaj9\").range(\"E3 G4\").rootless().voiceLead(); p",
  )
  let base_arp = chord_step_pitches(
    "let p = chord(\"Cm9 Bmaj9\").range(\"E3 G4\").rootless().voiceLead(); p.arp(\"0 1 2 3\")",
  )
  let base_bass = chord_step_pitches(
    "let p = chord(\"Cm9 Bmaj9\").range(\"E3 G4\").rootless().voiceLead(); p.bassline(\"E1 G2\")",
  )

  let shift_chords = chord_step_pitches(
    "let p = chord(\"Cm9 Bmaj9\").range(\"E3 G4\").rootless().voiceLead().transpose(3); p",
  )
  let shift_arp = chord_step_pitches(
    "let p = chord(\"Cm9 Bmaj9\").range(\"E3 G4\").rootless().voiceLead().transpose(3); p.arp(\"0 1 2 3\")",
  )
  let shift_bass = chord_step_pitches(
    "let p = chord(\"Cm9 Bmaj9\").range(\"E3 G4\").rootless().voiceLead().transpose(3); p.bassline(\"E1 G2\")",
  )

  let plus3 = (xs : Array[Array[Int32]]) => xs.map(g => g.map(p => p + 3))
  @debug.assert_eq(shift_chords, plus3(base_chords))
  @debug.assert_eq(shift_arp, plus3(base_arp))
  @debug.assert_eq(shift_bass, plus3(base_bass))
}

///|
test "mini arp & bassline: explicit voicing {Eb3,G3,Bb3,C4,D4}" {
  let arp = chord_step_pitches("chord(\"{Eb3,G3,Bb3,C4,D4}\").arp(\"0 2 4\")")
  @debug.assert_eq(arp, [[51], [58], [62]])

  let bass = chord_step_pitches(
    "chord(\"{Eb3,G3,Bb3,C4,D4}\").bassline(\"E1 G2\")",
  )
  @debug.assert_eq(bass, [[39]])
}

///|
test "mini arp & bassline: methods_after and invalid combinations" {
  let after_chord = @mini.methods_after("chord(\"Cm9 Bmaj9\")").map(c => c.name)
  assert_true(after_chord.contains("rootless"))
  assert_true(after_chord.contains("arp"))
  assert_true(after_chord.contains("bassline"))

  // Mutual exclusion between .bass() and .rootless()
  let after_rootless = @mini.methods_after("chord(\"Cm9\").rootless()").map(c => {
    c.name
  })
  assert_false(after_rootless.contains("rootless"))
  assert_false(after_rootless.contains("bass"))
  assert_true(after_rootless.contains("arp"))
  assert_true(after_rootless.contains("bassline"))

  let after_transpose = @mini.methods_after(
    "chord(\"Cm9\").voiceLead().transpose(2)",
  ).map(c => c.name)
  assert_true(after_transpose.contains("arp"))
  assert_true(after_transpose.contains("bassline"))

  // Rejects illegal combinations & out-of-range inputs
  assert_true(mini_compile_error("note(\"C4 E4\").arp(\"0 1\")") is Some(_))
  assert_true(mini_compile_error("note(\"C4 E4\").bassline()") is Some(_))
  assert_true(
    mini_compile_error("chord(\"C Am\").bass(\"root\").rootless()") is Some(_),
  )
  assert_true(
    mini_compile_error("chord(\"C Am\").rootless().bass(\"root\")") is Some(_),
  )
  assert_true(
    mini_compile_error("chord(\"C Am\").rootless().rootless()") is Some(_),
  )
  assert_true(
    mini_compile_error("chord(\"C\").arp(\"0 1\").arp(\"0 1\")") is Some(_),
  )
  assert_true(mini_compile_error("chord(\"C\").arp(\"0 1.5\")") is Some(_))
  assert_true(mini_compile_error("chord(\"C\").arp(\"0 99\")") is Some(_))
  assert_true(mini_compile_error("chord(\"C\").bassline(\"E1 F1\")") is Some(_))
}

///|
test "mini bass(): suggests .bassline() when given a two-pitch register" {
  guard mini_compile_error("chord(\"C Am\").bass(\"E1 G2\")") is Some(msg) else {
    fail("expected compile error for .bass(\"E1 G2\")")
  }
  assert_true(msg.contains(".bassline(\"E1 G2\")"), msg~)
}
