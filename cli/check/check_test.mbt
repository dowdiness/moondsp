///|
fn live(text : String) -> @check.Verdict raise {
  @check.check(text)
}

///|
fn report(verdict : @check.Verdict, path : String) -> String raise {
  guard verdict is Refused(refusal) else { fail("expected a refusal") }
  refusal.to_lines(path~).join("\n")
}

///|
fn layered_song() -> String {
  let parts = [ for i in 0..<96 => "part(\"p\{i}\",\"a\",0)" ].join(",")
  "song(section(\"a\",4,s(\"bd*256\")),\{parts})"
}

///|
fn seeds() -> Array[String] {
  [
    "s(\"bd sd\")",
    "note(\"60 [64 67]\").pan(\"0 1\").room(0.5).delay(0.4)",
    "s(\"kalimba_cs5 ~ hh*4\").gain(0.5)",
    "song(bpm(90),section(\"a\",3/4,note(\"60\")),part(\"a1\",\"a\"))",
    "bpm(84);\nlet k = s(\"bd(3,8)\");\nstack(k, s(\"~ cp\"))",
    "bpm(100);\n$: note(\"G4 ~ Bb4 C5 ~ G5 F5 Eb5saw.range(500, 3200).slow(4)\")",
    "note(\"c4 ?? e4\")",
    "s(\"bd(3,8000)\")",
    "s(\"[[[[[[[[[[[[[[[[[[[[bd]]]]]]]]]]]]]]]]]]]]\")",
    layered_song(),
  ]
}

///|
fn gen_source() -> @cqc.Generator[String] {
  let seeds = seeds()
  let inserted = @cqc.elements([
    "(", ")", "[", "]", "<", ">", ",", "~", "*", "@", ".", " ", "\n", "\"", "0",
    "9", "a", "😀",
  ])
  @cqc.elements(seeds).flat_map(seed => {
    @cqc.int_range(0, seed.length(), inclusive=false).flat_map(at => {
      @cqc.frequency([
        (1, @cqc.pure(seed)),
        (2, @cqc.pure("\{seed[:at]}\{seed[(at + 1).min(seed.length()):]}")),
        (2, inserted.map(c => "\{seed[:at]}\{c}\{seed[at:]}")),
      ])
    })
  })
}

///|
test "prop: the draft stage refuses exactly what the editor's draft refuses, with its problem" {
  let window = @scheduler.max_query_window_for(
    sample_rate=@meter.SampleRate(48000.0),
    frames=@meter.BlockFrames(128),
  )
  @qc.quick_check(
    @qc.forall(gen_source(), text => {
      let draft = Some(
        match @mini.Draft(text).check_playback_within(window) {
          Ok(_) => None
          Err(diagnostic) => Some(diagnostic)
        },
      ) catch {
        _ => None
      }
      let verdict = Some(live(text)) catch { _ => None }
      match (draft, verdict) {
        (None, None) => true
        (Some(None), Some(verdict)) => !(verdict is Refused(Unready(_, _)))
        (Some(Some(diagnostic)), Some(Refused(Unready(problem, place)))) =>
          problem == diagnostic.problem &&
          place.map(place => place.at) == problem.at()
        _ => false
      }
    }),
    max_success=300,
  )
}

///|
fn thousandths(n : Int32) -> String {
  let sign = if n < 0 { "-" } else { "" }
  let fraction = (n.abs() % 1000 + 1000).to_string()
  "\{sign}\{n.abs() / 1000}.\{fraction[1:]}"
}

///|
test "prop: a tempo is accepted exactly within 0.001..1000 BPM, as a song or a pattern" {
  let bodies = ["s(\"bd sd\")", "note(\"60 [64 67]\")", "s(\"kalimba_cs5*2\")"]
  let gen = @cqc.frequency([
    (3, @cqc.int_range(1, 1000000, inclusive=false)),
    (1, @cqc.int_range(1000001, 2000000, inclusive=false)),
    (1, @cqc.elements([-1000, 0, 1, 999999, 1000000, 1000001])),
  ]).zip(@cqc.elements(bodies).zip(@cqc.elements([false, true])))
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (n, (body, as_song)) = t
      let content = if as_song {
        "song(section(\"a\",1,\{body}),part(\"p\",\"a\"))"
      } else {
        body
      }
      let verdict = live("bpm(\{thousandths(n)});\n\{content}") catch {
        _ => return false
      }
      match verdict {
        Accepted(accepted) =>
          n >= 1 &&
          n <= 1000000 &&
          accepted.cue.score().bpm() == n.to_double() / 1000.0 &&
          (accepted.cue.score().kind() is Song) == as_song
        Refused(OffTempo(_)) => n > 1000000
        Refused(Unready(Mistake(_), _)) => n <= 0
        _ => false
      }
    }),
    max_success=200,
  )
}

///|
test "check reports unclosed parenthesis at its opening line and column" {
  let source = "note(\"D5 F5 A5 G5\").s(\"piano_c4\").lpf(sine.range(400, 2000)\n"
  let verdict = live(source)
  guard verdict is Refused(Unready(_, place)) else {
    fail("expected unready refusal")
  }
  assert_eq(place, Some({ at: 37, line: 1, column: 38, }))
  assert_true(report(verdict, "-").has_prefix("-:1:38: unclosed '('\n"))

  // Multiline nested unclosed parenthesis points at the unclosed `(` line.
  let multiline = "bpm(120);\nsong(\n  section(\"a\", 4, note(\"c4\")),\n  part(\"p\", \"a\")\n"
  let nested_verdict = live(multiline)
  guard nested_verdict is Refused(Unready(nested_problem, _)) else {
    fail("expected unready refusal")
  }
  assert_eq(nested_problem, Mistake(14, "unclosed '('"))
  assert_eq(report(nested_verdict, "-"), "-:2:5: unclosed '('")
}

///|
test "check accepts a gain above unity and reports positioned warnings" {
  let source = "bpm(120);\ns(\"bd ~ sd ~\").gain(1.5) +\nnote(\"D5 F5 A5 G5\").s(\"piano_c4\").gain(2)"
  let verdict = live(source)
  guard verdict is Accepted(accepted) else {
    fail("expected accepted verdict with warnings")
  }
  assert_eq(accepted.warnings, [
    {
      position: { at: 25, line: 2, column: 16, },
      message: "gain 1.5 is above unity (1) and may clip",
    },
    {
      position: { at: 71, line: 3, column: 35, },
      message: "gain 2 is above unity (1) and may clip",
    },
  ])
}

///|
test "check reports detailed expansion limit diagnostics" {
  // Single-pattern budget refusal.
  let pat_verdict = live("s(\"bd*60000\")")
  guard pat_verdict is Refused(Unready(OverLimit(Budget(pat_detail)), _)) else {
    fail("expected PatternBudget refusal")
  }
  assert_eq(pat_detail.budget, EventsPerBlock)
  assert_true(pat_detail.heaviest.is_empty())
  let pat_text = report(pat_verdict, "dense.mini")
  assert_true(
    pat_text.contains(
      "dense.mini:1:1: the score is over the limit for notes at once (",
    ),
  )
  assert_true(pat_text.contains(" of 256, "))

  // Multi-section song budget refusal names the heaviest section and cycle window.
  let song_verdict = live(layered_song())
  guard song_verdict is Refused(Unready(OverLimit(Budget(song_detail)), _)) else {
    fail("expected ArrangementBudget refusal")
  }
  assert_eq(
    song_detail.heaviest[0].source,
    @song.BudgetSource::Section(name="a"),
  )
  assert_eq(song_detail.budget, EventsPerBlock)
  let song_text = report(song_verdict, "song.mini")
  assert_true(
    song_text.contains(
      "song.mini: section a is over the limit for notes at once (",
    ) &&
    song_text.contains(" in cycles 0..4"),
  )
}

///|
/// A song that goes over a limit in line 5 of 6, after a sound of its own.
fn rainy(ply : Int32) -> String {
  let song =
    #|sound drop() { output decay(1); }
    #|let chords = chord("Am7 Dm7").s("pad").gain(0.2);
    #|let hats = s("drop hh*16");
    #|let bass = note("a2*4").s("bass");
    #|let rain = s("shaker*512").ply(PLY).gain(0.05);
    #|song(section("intro", 4, chords), section("ride", 8, stack(chords, bass, hats, rain)), part("i", "intro"), part("r", "ride"))
  song.replace(old="PLY", new="\{ply}")
}

///|
test "a refusal starts at the call to change, and changing it makes room" {
  inspect(
    report(live(rainy(52)), "rain.mini"),
    content=(
      #|rain.mini:5:27: the score is over the limit for notes at once (319 of 256, 124%) around cycle 4
      #|  The largest shares come from:
      #|    rain in ride (line 5)         116%
      #|    chords in ride (line 2)         3%
      #|    chords in intro (line 2)        3%
      #|    hats in ride (line 3)     under 1%
      #|    bass in ride (line 4)     under 1%
      #|  How it adds up along the heaviest single pattern:
      #|    5:12  s("shaker*512")                8
      #|    5:27  .ply(52)                     298
      #|          2 parts played in one block  319
      #|  To make room, lower a *n, .ply or .fast, or play fewer layers together.
    ),
  )
  guard live(rainy(40)) is Accepted(near) else { fail("expected it to play") }
  inspect(
    near.budget_lines().join("\n"),
    content=(
      #|It can be played live. The nearest limit is notes at once, at 98% (252 of 256), around cycle 4.
      #|  The largest shares come from:
      #|    rain in ride (line 5)          89%
      #|    chords in ride (line 2)         3%
      #|    chords in intro (line 2)        3%
      #|    hats in ride (line 3)           1%
      #|    bass in ride (line 4)     under 1%
      #|  How it adds up along the heaviest single pattern:
      #|    5:12  s("shaker*512")                8
      #|    5:27  .ply(40)                     230
      #|          2 parts played in one block  252
      #|  To make room, lower a *n, .ply or .fast, or play fewer layers together.
      #|  Other limits: pattern work 69%, note copies 54%, nesting 20%, pattern steps 18%, control reads 14%.
      #|  Under 10%: text, compiled size, pattern lookups, parts, notation, time precision.
    ),
  )
  // Well below the limit, nothing has to change.
  guard live(rainy(10)) is Accepted(far) else { fail("expected it to play") }
  assert_false(far.budget_lines().join("\n").contains("along the heaviest"))
}

///|
test "check reports offending let layer for time-precision refusals" {
  let source =
    #|let beat = s("bd ~ sd ~");
    #|let melody = note("C4/1000000000/1000000000");
    #|song(
    #|  section("glitch_bloom", 8, beat + melody),
    #|  part("p1", "glitch_bloom")
    #|)
  let verdict = live(source)
  guard verdict is Refused(Unready(OverLimit(Budget(detail)), _)) else {
    fail("expected PatternBudget refusal")
  }
  assert_eq(detail.budget, TimePrecision)
  assert_eq(
    detail.heaviest[0].source,
    @song.BudgetSource::Layer(
      section=Some("glitch_bloom"),
      name="melody",
      line=Some(2),
    ),
  )
  let text = report(verdict, "bloom.mini")
  assert_true(
    text.contains(
      "bloom.mini:2:14: melody in glitch_bloom (line 2) is over the limit for time precision (",
    ),
  )
}

///|
test "check accepts valid .delay() sends and delay() declarations and rejects invalid ones" {
  assert_true(live("note(\"C4 E4\").delay(0.4)") is Accepted(_, ..))
  assert_true(
    live("s(\"bd hh\").room(0.3).delay(sine.range(0, 0.5))") is Accepted(_, ..),
  )
  assert_true(
    live("delay(0.75, 1, 0.65, 0.5); note(\"C4 E4\").delay(0.4)")
    is Accepted(_, ..),
  )
  assert_true(
    live(
      "delay(0.5, 0.75, 0.6, 0.4); song(bpm(108), section(\"a\", 1, s(\"bd\").delay(0.4)), part(\"a1\", \"a\"))",
    )
    is Accepted(_, ..),
  )
  assert_true(
    live("song(delay(0.5), section(\"a\", 1, s(\"bd\")), part(\"a1\", \"a\"))")
    is Refused(_),
  )
  assert_true(live("note(\"C4\").delay(1.5)") is Refused(_))
  assert_true(live("note(\"C4\").delay(-0.1)") is Refused(_))
  assert_true(live("note(\"C4\").delay(0.4, 0.5)") is Refused(_))
  assert_true(live("delay(0); note(\"C4\")") is Refused(_))
  assert_true(live("delay(0.5, 0); note(\"C4\")") is Refused(_))
  assert_true(live("delay(0.5, 0.5, 0.98); note(\"C4\")") is Refused(_))
  assert_true(live("delay(0.5, 0.5, 0.5, 0.98); note(\"C4\")") is Refused(_))
  assert_true(live("delay(0.5); delay(0.75); note(\"C4\")") is Refused(_))
}

///|
test "check identifies earlier peak cycle window and top contributors in multi-section songs" {
  let source =
    #|let lead_a = s("bd*512");
    #|let mbira_slice = s("sd*384");
    #|let kal_motif = s("hh*256");
    #|let calm_pad = note("C4");
    #|song(
    #|  section("prism_lift", 16, lead_a),
    #|  section("euclidean_pulse", 16, mbira_slice),
    #|  section("orbit_seed", 16, kal_motif),
    #|  section("coda", 16, calm_pad),
    #|  part("p1", "prism_lift", 0),
    #|  part("p2", "prism_lift", 0),
    #|  part("p3", "prism_lift", 0),
    #|  part("p4", "prism_lift", 0),
    #|  part("p5", "prism_lift", 0),
    #|  part("p6", "prism_lift", 0),
    #|  part("p7", "prism_lift", 0),
    #|  part("p8", "prism_lift", 0),
    #|  part("p9", "prism_lift", 0),
    #|  part("p10", "prism_lift", 0),
    #|  part("p11", "prism_lift", 0),
    #|  part("p12", "prism_lift", 0),
    #|  part("p13", "prism_lift", 0),
    #|  part("p14", "prism_lift", 0),
    #|  part("p15", "prism_lift", 0),
    #|  part("p16", "prism_lift", 0),
    #|  part("p17", "prism_lift", 0),
    #|  part("p18", "prism_lift", 0),
    #|  part("p19", "prism_lift", 0),
    #|  part("p20", "prism_lift", 0),
    #|  part("p21", "prism_lift", 0),
    #|  part("p22", "prism_lift", 0),
    #|  part("p23", "prism_lift", 0),
    #|  part("p24", "prism_lift", 0),
    #|  part("p25", "prism_lift", 0),
    #|  part("p26", "prism_lift", 0),
    #|  part("p27", "prism_lift", 0),
    #|  part("p28", "prism_lift", 0),
    #|  part("p29", "prism_lift", 0),
    #|  part("p30", "prism_lift", 0),
    #|  part("p31", "prism_lift", 0),
    #|  part("p32", "prism_lift", 0),
    #|  part("e1", "euclidean_pulse", 0),
    #|  part("e2", "euclidean_pulse", 0),
    #|  part("e3", "euclidean_pulse", 0),
    #|  part("e4", "euclidean_pulse", 0),
    #|  part("e5", "euclidean_pulse", 0),
    #|  part("e6", "euclidean_pulse", 0),
    #|  part("e7", "euclidean_pulse", 0),
    #|  part("e8", "euclidean_pulse", 0),
    #|  part("e9", "euclidean_pulse", 0),
    #|  part("e10", "euclidean_pulse", 0),
    #|  part("e11", "euclidean_pulse", 0),
    #|  part("e12", "euclidean_pulse", 0),
    #|  part("e13", "euclidean_pulse", 0),
    #|  part("e14", "euclidean_pulse", 0),
    #|  part("e15", "euclidean_pulse", 0),
    #|  part("e16", "euclidean_pulse", 0),
    #|  part("o1", "orbit_seed", 0),
    #|  part("o2", "orbit_seed", 0),
    #|  part("o3", "orbit_seed", 0),
    #|  part("o4", "orbit_seed", 0),
    #|  part("o5", "orbit_seed", 0),
    #|  part("o6", "orbit_seed", 0),
    #|  part("o7", "orbit_seed", 0),
    #|  part("o8", "orbit_seed", 0),
    #|  part("end1", "coda", 20),
    #|  part("end2", "coda", 36)
    #|)
  let verdict = live(source)
  guard verdict is Refused(Unready(OverLimit(Budget(detail)), _)) else {
    fail("expected ArrangementBudget refusal")
  }
  assert_eq(detail.window, Some(@time.Span::cycles(0, 16)))
  assert_true(detail.heaviest.length() >= 3)
  assert_eq(
    detail.heaviest[0].source,
    @song.BudgetSource::Layer(
      section=Some("prism_lift"),
      name="lead_a",
      line=Some(1),
    ),
  )
  assert_eq(
    detail.heaviest[1].source,
    @song.BudgetSource::Layer(
      section=Some("euclidean_pulse"),
      name="mbira_slice",
      line=Some(2),
    ),
  )
  assert_eq(
    detail.heaviest[2].source,
    @song.BudgetSource::Layer(
      section=Some("orbit_seed"),
      name="kal_motif",
      line=Some(3),
    ),
  )
  let text = report(verdict, "song.mini")
  assert_true(
    text.contains("in cycles 0..16") &&
    text.contains("The largest shares come from:") &&
    text.contains("lead_a in prism_lift") &&
    text.contains("mbira_slice in euclidean_pulse") &&
    text.contains("kal_motif in orbit_seed"),
  )
}

///|
test "check handles every wrapping stack without out-of-bounds crash" {
  let source =
    #|let a = s("bd");
    #|let b = s("sd*24000");
    #|stack(a, b).every(2, rev())
  let verdict = live(source)
  guard verdict is Refused(Unready(OverLimit(Budget(detail)), _)) else {
    fail("expected PlaybackBudget refusal for stack().every()")
  }
  assert_eq(detail.budget, QueryWork)
  assert_true(detail.usage is Measured(_))
}

///|
test "check splits additive layer shares and preserves section window on single-section refusal" {
  let source =
    #|let a = s("bd*13500");
    #|let b = s("sd*13500");
    #|song(
    #|  section("mix", 4, a + b),
    #|  part("p1", "mix", 0)
    #|)
  let verdict = live(source)
  guard verdict is Refused(Unready(OverLimit(Budget(detail)), _)) else {
    fail("expected PlaybackBudget refusal for section mix")
  }
  assert_eq(detail.budget, EventsPerBlock)
  assert_eq(detail.window, Some(@time.Span::cycles(0, 4)))
  assert_eq(detail.heaviest.length(), 2)
  assert_eq(
    detail.heaviest[0].source,
    @song.BudgetSource::Layer(section=Some("mix"), name="a", line=Some(1)),
  )
  assert_eq(
    detail.heaviest[1].source,
    @song.BudgetSource::Layer(section=Some("mix"), name="b", line=Some(2)),
  )
  guard detail.heaviest[0].usage is Measured(used_a) &&
    detail.heaviest[1].usage is Measured(used_b) else {
    fail("expected measured shares for layers a and b")
  }
  assert_true(used_a < 200.0 && used_a > 100.0)
  assert_true(used_b < 200.0 && used_b > 100.0)
}

///|
test "check reports seam peak window intersecting both adjacent sections" {
  // Either section fits alone. Where they meet, both have notes that are cut.
  let source =
    #|song(
    #|  section("a", 4, s("bd*22800")),
    #|  section("b", 4, s("sd*22800")),
    #|  part("p1", "a", 0),
    #|  part("p2", "b", 4)
    #|)
  let verdict = live(source)
  guard verdict is Refused(Unready(OverLimit(Budget(detail)), _)) else {
    fail("expected PlaybackBudget refusal at section seam")
  }
  assert_eq(detail.budget, EventsPerBlock)
  guard detail.window is Some(window) else {
    fail("expected peak cycle window at seam")
  }
  let four = @time.Span::cycles(4, 4).start
  // Half-open [window.start, window.end) must intersect both [0, 4) and [4, 8).
  assert_true(window.start < four && window.end > four)
  assert_eq(detail.heaviest.length(), 2)
  assert_eq(detail.heaviest[0].source, @song.BudgetSource::Section(name="a"))
  assert_eq(detail.heaviest[1].source, @song.BudgetSource::Section(name="b"))
}

///|
test "check attributes use-site .ply() and .slow() transforms to their layer" {
  let ply_verdict = live(
    (
      #|let kick = s("bd");
      #|let hats = s("hh*512");
      #|kick.ply(64).ply(64).ply(8) + hats
    ),
  )
  guard ply_verdict is Refused(Unready(OverLimit(Budget(detail)), _)) else {
    fail("expected events-per-block refusal for ply-heavy layer")
  }
  assert_eq(detail.budget, @song.PlaybackBudget::EventsPerBlock)
  assert_eq(
    detail.heaviest[0].source,
    @song.BudgetSource::Layer(section=None, name="kick", line=Some(1)),
  )
  assert_true(detail.heaviest[0].usage is Measured(n) && n > 256.0)
  let slow_verdict = live(
    (
      #|let kick = s("bd");
      #|let hats = s("hh*512");
      #|kick.slow(1000000000) + hats
    ),
  )
  guard slow_verdict is Refused(Unready(OverLimit(Budget(slow_detail)), _)) else {
    fail("expected time-precision refusal for slow-heavy layer")
  }
  assert_eq(slow_detail.budget, @song.PlaybackBudget::TimePrecision)
  assert_eq(
    slow_detail.heaviest[0].source,
    @song.BudgetSource::Layer(section=None, name="kick", line=Some(1)),
  )
  assert_true(slow_detail.heaviest[0].usage is Measured(n) && n >= 1000000000.0)
}

///|
test "check reports global arrangement peak rather than stopping at first exceeding section" {
  let verdict = live(
    (
      #|let kick = s("bd");
      #|song(
      #|  section("hot", 4, kick.ply(64).ply(64).ply(6)),
      #|  part("a", "hot", 0),
      #|  part("b", "hot", 8),
      #|  part("c", "hot", 8)
      #|)
    ),
  )
  guard verdict is Refused(Unready(OverLimit(Budget(detail)), _)) else {
    fail("expected events-per-block refusal for stacked hot parts")
  }
  assert_eq(detail.budget, @song.PlaybackBudget::EventsPerBlock)
  assert_eq(detail.window, Some(@time.Span::cycles(8, 12)))
  assert_true(detail.usage is Measured(n) && n > 512.0)
  assert_eq(
    detail.heaviest[0].source,
    @song.BudgetSource::Layer(section=Some("hot"), name="kick", line=Some(1)),
  )
  assert_true(detail.heaviest[0].usage is Measured(n) && n > 512.0)
}

///|
test "check reports draft composite work as QueryWork rather than compiled QueryCalls" {
  let source = "s(\"bd*64\").ply(64).ply(3)" +
    Array::make(14, ".degradeBy(0.1)").join("")
  let verdict = live(source)
  guard verdict is Refused(Unready(OverLimit(Budget(detail)), _)) else {
    fail("expected query-work refusal for chained degradeBy draft")
  }
  assert_eq(detail.budget, @song.PlaybackBudget::QueryWork)
}

///|
test "check preserves dominant layer across .rev() placement on stacked layers" {
  let base =
    #|let a = s("bd").fast(360).ply(64);
    #|let b = s("sd").fast(180).ply(64);
    #|
  assert_true(live(base + "b.rev()") is Accepted(_, ..))
  guard live(base + "a.rev()") is Refused(Unready(OverLimit(Budget(alone)), _)) else {
    fail("expected a.rev() alone to exceed events-per-block")
  }
  guard live(base + "a.rev() + b.rev()")
    is Refused(Unready(OverLimit(Budget(direct)), _)) else {
    fail("expected a.rev() + b.rev() to exceed events-per-block")
  }
  guard live(base + "(a + b).rev()")
    is Refused(Unready(OverLimit(Budget(shared)), _)) else {
    fail("expected (a + b).rev() to exceed events-per-block")
  }
  assert_eq(direct.budget, @song.PlaybackBudget::EventsPerBlock)
  assert_eq(shared.budget, @song.PlaybackBudget::EventsPerBlock)
  assert_eq(direct.usage, shared.usage)
  assert_eq(
    direct.heaviest[0].source,
    @song.BudgetSource::Layer(section=None, name="a", line=Some(1)),
  )
  assert_eq(
    shared.heaviest[0].source,
    @song.BudgetSource::Layer(section=None, name="a", line=Some(1)),
  )
  assert_eq(shared.heaviest[0].usage, direct.heaviest[0].usage)
  assert_eq(shared.heaviest[0].usage, alone.usage)
}

///|
test "check attributes named anonymous stacks to their binding names without branch collision" {
  let defs =
    #|let drums = s("bd*256, sd*256");
    #|let perc = s("hh*256, cp*256");
    #|
  guard live(defs + "drums.ply(48) + perc.ply(24)")
    is Refused(Unready(OverLimit(Budget(direct)), _)) else {
    fail("expected drums.ply(48) + perc.ply(24) to exceed events-per-block")
  }
  guard live(defs + "drums.fast(1).ply(48) + perc.fast(1).ply(24)")
    is Refused(Unready(OverLimit(Budget(neutral)), _)) else {
    fail("expected neutral fast(1) variant to exceed events-per-block")
  }
  assert_eq(direct.budget, @song.PlaybackBudget::EventsPerBlock)
  assert_eq(direct.usage, neutral.usage)
  assert_eq(
    direct.heaviest[0].source,
    @song.BudgetSource::Layer(section=None, name="drums", line=Some(1)),
  )
  assert_eq(
    direct.heaviest[1].source,
    @song.BudgetSource::Layer(section=None, name="perc", line=Some(2)),
  )
  assert_eq(direct.heaviest[0].usage, neutral.heaviest[0].usage)
  assert_eq(direct.heaviest[1].usage, neutral.heaviest[1].usage)
}

///|
test "check collapses nested anonymous stacks onto outer branches without collision" {
  guard live("s(\"bd*256,sd*256\").ply(48) + s(\"hh*256,cp*256\").ply(24)")
    is Refused(Unready(OverLimit(Budget(detail)), _)) else {
    fail("expected events-per-block refusal for nested anonymous stacks")
  }
  assert_eq(detail.budget, @song.PlaybackBudget::EventsPerBlock)
  assert_eq(detail.heaviest.map(share => "\{share.source}"), [
    "s(\"bd*256,sd*256\").ply(48) (line 1)", "s(\"hh*256,cp*256\").ply(24) (line 1)",
  ])
  assert_true(
    detail.heaviest[0].usage is Measured(first) &&
    first > 277.0 &&
    first < 278.0,
  )
  assert_true(
    detail.heaviest[1].usage is Measured(second) &&
    second > 140.0 &&
    second < 141.0,
  )
}

///|
test "check preserves dominant layer across .every() boundary cost composition" {
  let defs =
    #|let a = s("bd").fast(400).ply(64);
    #|let b = s("sd").fast(200).ply(64);
    #|
  assert_true(live(defs + "b") is Accepted(_, ..))
  guard live(defs + "a.every(2, slow(1.5))")
    is Refused(Unready(OverLimit(Budget(alone)), _)) else {
    fail("expected a.every(2, slow(1.5)) alone to exceed events-per-block")
  }
  guard live(defs + "a.every(2, slow(1.5)) + b")
    is Refused(Unready(OverLimit(Budget(combined)), _)) else {
    fail("expected a.every(2, slow(1.5)) + b to exceed events-per-block")
  }
  assert_eq(combined.budget, @song.PlaybackBudget::EventsPerBlock)
  assert_eq(
    combined.heaviest[0].source,
    @song.BudgetSource::Layer(section=None, name="a", line=Some(1)),
  )
  assert_eq(combined.heaviest[0].usage, alone.usage)
}

///|
test "check reattributes anonymous branches inside mixed named stacks to their parent binding" {
  let source =
    #|let kick = s("bd");
    #|let snare = s("sd");
    #|let drums = stack(kick, s("hh*256").ply(50));
    #|let perc = stack(snare, s("cp*256").ply(50));
    #|drums + perc
  guard live(source) is Refused(Unready(OverLimit(Budget(detail)), _)) else {
    fail("expected drums + perc to exceed events-per-block")
  }
  assert_eq(detail.budget, @song.PlaybackBudget::EventsPerBlock)
  assert_eq(
    detail.heaviest[0].source,
    @song.BudgetSource::Layer(section=None, name="perc", line=Some(4)),
  )
  assert_eq(
    detail.heaviest[1].source,
    @song.BudgetSource::Layer(section=None, name="drums", line=Some(3)),
  )
  assert_true(
    detail.heaviest[0].usage is Measured(first) &&
    first > 144.0 &&
    first < 145.0,
  )
  assert_true(
    detail.heaviest[1].usage is Measured(second) &&
    second > 144.0 &&
    second < 145.0,
  )
}

///|
fn pad_stack(layers : Int32) -> String {
  let layer = "note(\"C4\").s(\"pad\")" + ".pan(0)".repeat(29)
  Array::make(layers, layer).join(" + ")
}

///|
/// Two pad sections of the given layer counts, separated by a silent one.
fn two_pad_sections(first : Int32, second : Int32) -> String {
  "song(section(\"first\", 4, \{pad_stack(first)}), section(\"rest\", 4, silence()), section(\"second\", 4, \{pad_stack(second)}), part(\"p1\", \"first\"), part(\"p2\", \"rest\"), part(\"p3\", \"second\"))"
}

///|
fn block_read_refusal(
  source : String,
) -> (@check.Verdict, @song.BudgetUse) raise {
  let verdict = live(source)
  guard verdict is Refused(Unready(OverLimit(Budget(detail)), _)) else {
    fail("expected a playback budget refusal")
  }
  assert_eq(detail.budget, BlockReads)
  (verdict, detail)
}

///|
test "check blames the heavier of two sections far over the read budget" {
  // One pad layer costs 1044 block reads. The 10/12 pair is the control: both
  // of its sections stay below the 16385 at which admission stops counting.
  let (_, control_first) = block_read_refusal(two_pad_sections(12, 10))
  let (_, control_second) = block_read_refusal(two_pad_sections(10, 12))
  for
    row in [
      (12, 10, "first", "12528", "152%"),
      (10, 12, "second", "12528", "152%"),
      (14, 17, "second", "17748", "216%"),
      (17, 14, "first", "17748", "216%"),
    ] {
    let (first, second, heavier, used, percent) = row
    let (verdict, detail) = block_read_refusal(two_pad_sections(first, second))
    let text = report(verdict, "two.mini")
    let label = "\{first}/\{second}: \{text}"
    let window = if heavier == "first" {
      control_first.window
    } else {
      control_second.window
    }
    assert_eq(detail.window, window, msg=label)
    assert_eq(detail.heaviest.length(), 5, msg=label)
    let places : Set[(Int32, Int32)] = Set([])
    for share in detail.heaviest {
      guard share.source is Branch(section=Some(section), line~, column~, ..) else {
        fail(label)
      }
      assert_eq(section, heavier, msg=label)
      places.insert((line, column))
    }
    assert_eq(places.length(), 5, msg=label)
    assert_true(text.contains("(\{used} of 8192, \{percent})"), msg=text)
  }
}

///|
test "check's block-read total follows every layer of a dense stack" {
  for layers in [10, 12, 14, 16, 17] {
    let (_, detail) = block_read_refusal(pad_stack(layers))
    assert_eq(detail.usage, Measured(1044.0 * layers.to_double()))
  }
}

///|
test "check counts every lap of a very short repeating song" {
  // A block spans more than 16385 laps from 1/1800000 on. The draft refuses
  // these songs, so its totals reach the report without being compiled.
  for row in [(900000, "20003"), (1800000, "40003"), (3600000, "80003")] {
    let (length, used) = row
    let verdict = live(
      "song(section(\"a\", 1/\{length}, s(\"bd\")), part(\"p\", \"a\")).repeat()",
    )
    guard verdict is Refused(Unready(OverLimit(Budget(detail)), _)) else {
      fail("expected a playback budget refusal")
    }
    let text = report(verdict, "short.mini")
    assert_true(text.contains("(\{used} of 256, "), msg=text)
    assert_eq(detail.budget, EventsPerBlock)
    assert_eq(detail.heaviest[0].usage, detail.usage)
  }
}

///|
test "scramble chains and every/jux combinations pass default 128-frame admission" {
  for
    src in [
      "s(\"hh*16\").scramble(16).scramble(16).scramble(16)", "s(\"hh*16\").scramble(8,0.5).every(4, scramble(16)).jux(scramble(8,1,3))",
    ] {
    guard live(src) is Accepted(_) else { fail("expected Accepted for \{src}") }
  }
}

///|
test "a refusal shows how the call is written, or what can stand there" {
  inspect(
    [
      "s(\"bd*4\").reverb(0.5)", "s(\"bd\").every(4, .rev())", "s(\"bd\").pan(sine.wobble(1))",
      "sound reed(pitch, open = 900) { output 0.3 * saw(pitch).lpf(open); } note(\"c3\").s(\"reed\").opn(400)",
    ]
    .map(source => report(live(source), "-"))
    .join("\n"),
    content=(
      #|-:1:11: unknown method 'reverb'; did you mean '.room'?
      #|  .room(value)  reverb: how much goes to the shared room (space, hall, wet), from 0 to 1
      #|                as in s("bd*4") + s("~ sd").room(0.5)
      #|Run moondsp without a score for all that a score can say.
      #|-:1:18: every() takes a method here, without a dot before it
      #|  .every(n, f)  do f in the first of every n cycles (variation, sometimes, occasionally)
      #|                as in s("bd hh sd hh").every(4, fast(2).gain(0.5))
      #|Run moondsp without a score for all that a score can say.
      #|-:1:18: unknown signal method 'wobble'; use '.range', '.fast', or '.slow'
      #|  .range(from, to)  move between these two values in place of 0 and 1 (depth, scale)
      #|                    as in s("hh*8").pan(sine.range(-1, 1))
      #|  .fast(factor)     move this many times as fast (faster)
      #|                    as in s("hh*8").gain(saw.fast(2))
      #|  .slow(factor)     take this many cycles (slower)
      #|                    as in s("hh*8").gain(sine.slow(4))
      #|Run moondsp without a score for all that a score can say.
      #|-:1:91: unknown method 'opn'; did you mean '.open'?
      #|  .open(value)  an input of 'reed'; 900 without it
      #|Run moondsp without a score for all that a score can say.
    ),
  )
  let own = "sound echo(signal, time) { output 0.5 * signal.ago(time); } sound reed(pitch, open = 900) { output 0.3 * saw(pitch).lpf(open); } "
  for
    case in [
      ("ecco(1)", "; did you mean '.echo'?\n  .echo(time)  "),
      // The author's own names come before those of Mini.
      ("florb(3)", "\nWhat can stand here: echo, open, fast, slow, "),
      ("every(2, florb(3))", "\nWhat can stand here: echo, open, fast, slow, "),
    ] {
    let (call, text) = case
    let refusal = report(live("\{own}note(\"c4\").\{call}"), "-")
    assert_true(refusal.contains(text), msg=refusal)
  }
}
