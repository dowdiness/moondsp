///|
fn live(text : String) -> @check.Verdict raise {
  @check.check(text, @check.player(sample_rate=48000, block_size=128))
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
        (
          2,
          @cqc.pure("\{seed[:at]}\{seed[@cmp.minimum(at + 1, seed.length()):]}"),
        ),
        (2, inserted.map(c => "\{seed[:at]}\{c}\{seed[at:]}")),
      ])
    })
  })
}

///|
test "prop: the draft stage refuses exactly what the editor's draft refuses, with its problem" {
  let window = @scheduler.max_query_window_for(
    sample_rate=@transport.SampleRate(48000.0),
    frames=@transport.BlockFrames(128),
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
        (Some(None), Some(verdict)) => !(verdict is Refused(Unready(_)))
        (Some(Some(diagnostic)), Some(Refused(Unready(problem)))) =>
          match (diagnostic.problem(), problem) {
            (Mistake(at, message), Mistake(position, refused)) =>
              position.at == at && refused == message
            (OverLimit(limit), OverLimit(refused)) => refused == limit
            (Internal(message), Internal(refused)) => refused == message
            _ => false
          }
        _ => false
      }
    }),
    max_success=300,
  )
}

///|
test "prop: a format is refused naming its rate and block size, or plays blocks of that size" {
  let gen = @cqc.frequency([
    (3, @cqc.elements([44100, 48000, 96000, 8000, 22050])),
    (1, @cqc.int_range(-10, 200000, inclusive=false)),
  ]).zip(
    @cqc.frequency([
      (3, @cqc.elements([1, 64, 128, 512, 65536])),
      (1, @cqc.int_range(-10, 70000, inclusive=false)),
    ]),
  )
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (sample_rate, block_size) = t
      try
        @check.player(sample_rate~, block_size~).block_size() == block_size
      catch {
        UnsupportedFormat(sample_rate=rate, block_size=block) =>
          rate == sample_rate && block == block_size
        IncompatibleCatalog => false
      }
    }),
    max_success=150,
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
        Refused(Unready(Mistake(_))) => n <= 0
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
  guard verdict is Refused(Unready(problem)) else {
    fail("expected unready refusal")
  }
  assert_eq(problem, Mistake({ at: 37, line: 1, column: 38, }, "unclosed '('"))
  let report : @check.Report = { sample_rate: 48000, block_size: 128, verdict, }
  assert_eq(report.to_lines(path="-").join("\n"), "-:1:38: unclosed '('")

  // Multiline nested unclosed parenthesis points at the unclosed `(` line.
  let multiline = "bpm(120);\nsong(\n  section(\"a\", 4, note(\"c4\")),\n  part(\"p\", \"a\")\n"
  let nested_verdict = live(multiline)
  guard nested_verdict is Refused(Unready(nested_problem)) else {
    fail("expected unready refusal")
  }
  assert_eq(
    nested_problem,
    Mistake({ at: 14, line: 2, column: 5, }, "unclosed '('"),
  )
  let nested_report : @check.Report = {
    sample_rate: 48000,
    block_size: 128,
    verdict: nested_verdict,
  }
  assert_eq(nested_report.to_lines(path="-").join("\n"), "-:2:5: unclosed '('")
}

///|
test "check accepts out-of-range control values and reports positioned warnings" {
  let source = "bpm(120);\ns(\"bd ~ sd ~\").gain(1.5) +\nnote(\"D5 F5 A5 G5\").s(\"piano_c4\").pan(2)"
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
      message: "pan 2 is past the right edge (1); voices reject pan outside -1 to 1",
    },
  ])
  let report : @check.Report = { sample_rate: 48000, block_size: 128, verdict, }
  assert_eq(
    report.to_lines(path="mix.mini").join("\n"),
    "mix.mini: ok (pattern, 120 bpm)\nmix.mini:2:16: warning: gain 1.5 is above unity (1) and may clip\nmix.mini:3:35: warning: pan 2 is past the right edge (1); voices reject pan outside -1 to 1",
  )
  let json = report.to_json(path="mix.mini")
  assert_true(
    json
    is {
      "accepted": True,
      "warnings": [
        {
          "at": Number(25.0, ..),
          "line": Number(2.0, ..),
          "column": Number(16.0, ..),
          "message": String("gain 1.5 is above unity (1) and may clip"),
          ..
        },
        {
          "at": Number(71.0, ..),
          "line": Number(3.0, ..),
          "column": Number(35.0, ..),
          "message": String(
            "pan 2 is past the right edge (1); voices reject pan outside -1 to 1",
          ),
          ..
        },
      ],
      ..
    },
  )
}

///|
test "check reports detailed expansion limit diagnostics in text and JSON" {
  // Single-pattern budget refusal.
  let pat_verdict = live("s(\"bd*60000\")")
  guard pat_verdict is Refused(Unready(OverLimit(PlaybackBudget(pat_detail)))) else {
    fail("expected PatternBudget refusal")
  }
  assert_eq(pat_detail.budget, EventsPerBlock)
  assert_true(pat_detail.heaviest.is_empty())
  let pat_report : @check.Report = {
    sample_rate: 48000,
    block_size: 128,
    verdict: pat_verdict,
  }
  let pat_text = pat_report.to_lines(path="dense.mini").join("\n")
  assert_true(
    pat_text.contains("dense.mini: playback source exceeds events per block ("),
  )
  assert_true(pat_text.contains(" / 256, "))
  let pat_json = pat_report.to_json(path="dense.mini")
  assert_true(
    pat_json
    is {
      "accepted": False,
      "stage": "draft",
      "problem": {
        "kind": "over-limit",
        "limit": "budget-exceeded",
        "budget": "events-per-block",
        "used": Number(m, ..),
        "maximum": Number(256.0, ..),
        "message": String(msg),
        ..
      },
      ..
    } &&
    m > 256.0 &&
    msg.contains("events per block"),
  )

  // Multi-section song budget refusal names the heaviest section and cycle window.
  let song_verdict = live(layered_song())
  guard song_verdict is Refused(Unready(OverLimit(PlaybackBudget(song_detail)))) else {
    fail("expected ArrangementBudget refusal")
  }
  assert_eq(
    song_detail.heaviest[0].source,
    @mini.BudgetSource::Section(name="a"),
  )
  assert_eq(song_detail.budget, EventsPerBlock)
  let song_report : @check.Report = {
    sample_rate: 48000,
    block_size: 128,
    verdict: song_verdict,
  }
  let song_text = song_report.to_lines(path="song.mini").join("\n")
  assert_true(
    song_text.contains("song.mini: section \"a\" exceeds events per block (") &&
    song_text.contains(" in cycles 0..4"),
  )
  let song_json = song_report.to_json(path="song.mini")
  assert_true(
    song_json
    is {
      "accepted": False,
      "stage": "draft",
      "problem": {
        "kind": "over-limit",
        "limit": "budget-exceeded",
        "budget": "events-per-block",
        "used": Number(sm, ..),
        "maximum": Number(256.0, ..),
        "window": { "start": "0", "end": "4", .. },
        "heaviest": [{ "section": "a", "used": Number(_, ..), .. }, ..],
        "message": String(smsg),
        ..
      },
      ..
    } &&
    sm > 256.0 &&
    smsg.contains("section \"a\""),
  )
}

///|
test "check reports offending let layer in text and json for time-precision refusals" {
  let source =
    #|let beat = s("bd ~ sd ~");
    #|let melody = note("C4/1000000000/1000000000");
    #|song(
    #|  section("glitch_bloom", 8, beat + melody),
    #|  part("p1", "glitch_bloom")
    #|)
  let verdict = live(source)
  guard verdict is Refused(Unready(OverLimit(PlaybackBudget(detail)))) else {
    fail("expected PatternBudget refusal")
  }
  assert_eq(detail.budget, TimePrecision)
  assert_eq(
    detail.heaviest[0].source,
    @mini.BudgetSource::Layer(section=Some("glitch_bloom"), name="melody"),
  )
  let report : @check.Report = { sample_rate: 48000, block_size: 128, verdict, }
  let text = report.to_lines(path="bloom.mini").join("\n")
  assert_true(
    text.contains(
      "bloom.mini: section \"glitch_bloom\" (layer \"melody\") exceeds time precision (",
    ),
  )
  let json = report.to_json(path="bloom.mini")
  assert_true(
    json
    is {
      "accepted": False,
      "stage": "draft",
      "problem": {
        "kind": "over-limit",
        "limit": "budget-exceeded",
        "budget": "time-precision",
        "heaviest": [{ "section": "glitch_bloom", "layer": "melody", .. }, ..],
        "message": String(msg),
        ..
      },
      ..
    } &&
    msg.contains("layer \"melody\""),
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
test "player rejects a catalog with host-defined instruments as IncompatibleCatalog" {
  let custom = @sound.Catalog::standard().add_instrument("stone")
  let mut incompatible = false
  try {
    let _ = @check.player(sample_rate=48000, block_size=128, catalog=custom)
  } catch {
    IncompatibleCatalog => incompatible = true
    UnsupportedFormat(..) => ()
  }
  assert_true(incompatible)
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
  guard verdict is Refused(Unready(OverLimit(PlaybackBudget(detail)))) else {
    fail("expected ArrangementBudget refusal")
  }
  assert_eq(detail.window, Some(@mini.CycleWindow::cycles(0, 16)))
  assert_true(detail.heaviest.length() >= 3)
  assert_eq(
    detail.heaviest[0].source,
    @mini.BudgetSource::Layer(section=Some("prism_lift"), name="lead_a"),
  )
  assert_eq(
    detail.heaviest[1].source,
    @mini.BudgetSource::Layer(
      section=Some("euclidean_pulse"),
      name="mbira_slice",
    ),
  )
  assert_eq(
    detail.heaviest[2].source,
    @mini.BudgetSource::Layer(section=Some("orbit_seed"), name="kal_motif"),
  )
  let report : @check.Report = { sample_rate: 48000, block_size: 128, verdict, }
  let text = report.to_lines(path="song.mini").join("\n")
  assert_true(
    text.contains("in cycles 0..16") &&
    text.contains("heaviest contributors:") &&
    text.contains("section \"prism_lift\" (layer \"lead_a\")") &&
    text.contains("section \"euclidean_pulse\" (layer \"mbira_slice\")") &&
    text.contains("section \"orbit_seed\" (layer \"kal_motif\")"),
  )
  let json = report.to_json(path="song.mini")
  assert_true(
    json
    is {
      "accepted": False,
      "problem": {
        "kind": "over-limit",
        "limit": "budget-exceeded",
        "window": { "start": "0", "end": "16", .. },
        "heaviest": [
          { "section": "prism_lift", "layer": "lead_a", .. },
          { "section": "euclidean_pulse", "layer": "mbira_slice", .. },
          { "section": "orbit_seed", "layer": "kal_motif", .. },
          ..,
        ],
        ..
      },
      ..
    },
  )
}

///|
test "check handles every wrapping stack without out-of-bounds crash" {
  let source =
    #|let a = s("bd");
    #|let b = s("sd*12000");
    #|stack(a, b).every(2, rev())
  let verdict = live(source)
  guard verdict is Refused(Unready(OverLimit(PlaybackBudget(detail)))) else {
    fail("expected PlaybackBudget refusal for stack().every()")
  }
  assert_eq(detail.budget, EventsPerBlock)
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
  guard verdict is Refused(Unready(OverLimit(PlaybackBudget(detail)))) else {
    fail("expected PlaybackBudget refusal for section mix")
  }
  assert_eq(detail.budget, EventsPerBlock)
  assert_eq(detail.window, Some(@mini.CycleWindow::cycles(0, 4)))
  assert_eq(detail.heaviest.length(), 2)
  assert_eq(
    detail.heaviest[0].source,
    @mini.BudgetSource::Layer(section=Some("mix"), name="a"),
  )
  assert_eq(
    detail.heaviest[1].source,
    @mini.BudgetSource::Layer(section=Some("mix"), name="b"),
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
  let source =
    #|song(
    #|  section("a", 4, s("bd*13500")),
    #|  section("b", 4, s("sd*13500")),
    #|  part("p1", "a", 0),
    #|  part("p2", "b", 4)
    #|)
  let verdict = live(source)
  guard verdict is Refused(Unready(OverLimit(PlaybackBudget(detail)))) else {
    fail("expected PlaybackBudget refusal at section seam")
  }
  assert_eq(detail.budget, EventsPerBlock)
  guard detail.window is Some(window) else {
    fail("expected peak cycle window at seam")
  }
  let four = @mini.CycleWindow::cycles(4, 4).start
  // Half-open [window.start, window.end) must intersect both [0, 4) and [4, 8).
  assert_true(window.start < four && window.end > four)
  assert_eq(detail.heaviest.length(), 2)
  assert_eq(detail.heaviest[0].source, @mini.BudgetSource::Section(name="a"))
  assert_eq(detail.heaviest[1].source, @mini.BudgetSource::Section(name="b"))
}

///|
test "check attributes use-site .ply() and .slow() transforms to their layer" {
  let ply_verdict = live(
    (
      #|let kick = s("bd");
      #|let hats = s("hh*512");
      #|kick.ply(16).ply(8) + hats
    ),
  )
  guard ply_verdict is Refused(Unready(OverLimit(PlaybackBudget(detail)))) else {
    fail("expected events-per-block refusal for ply-heavy layer")
  }
  assert_eq(detail.budget, @mini.PlaybackBudget::EventsPerBlock)
  assert_eq(
    detail.heaviest[0].source,
    @mini.BudgetSource::Layer(section=None, name="kick"),
  )
  assert_true(detail.heaviest[0].usage is Measured(n) && n > 256.0)
  let slow_verdict = live(
    (
      #|let kick = s("bd");
      #|let hats = s("hh*512");
      #|kick.slow(1000000000) + hats
    ),
  )
  guard slow_verdict is Refused(Unready(OverLimit(PlaybackBudget(slow_detail)))) else {
    fail("expected time-precision refusal for slow-heavy layer")
  }
  assert_eq(slow_detail.budget, @mini.PlaybackBudget::TimePrecision)
  assert_eq(
    slow_detail.heaviest[0].source,
    @mini.BudgetSource::Layer(section=None, name="kick"),
  )
  assert_true(slow_detail.heaviest[0].usage is Measured(n) && n >= 1000000000.0)
}

///|
test "check reports global arrangement peak rather than stopping at first exceeding section" {
  let verdict = live(
    (
      #|let kick = s("bd");
      #|song(
      #|  section("hot", 4, kick.ply(16).ply(8)),
      #|  part("a", "hot", 0),
      #|  part("b", "hot", 8),
      #|  part("c", "hot", 8)
      #|)
    ),
  )
  guard verdict is Refused(Unready(OverLimit(PlaybackBudget(detail)))) else {
    fail("expected events-per-block refusal for stacked hot parts")
  }
  assert_eq(detail.budget, @mini.PlaybackBudget::EventsPerBlock)
  assert_eq(detail.window, Some(@mini.CycleWindow::cycles(8, 12)))
  assert_true(detail.usage is Measured(n) && n > 512.0)
  assert_eq(
    detail.heaviest[0].source,
    @mini.BudgetSource::Layer(section=Some("hot"), name="kick"),
  )
  assert_true(detail.heaviest[0].usage is Measured(n) && n > 512.0)
}

///|
test "check reports draft composite work as QueryWork rather than compiled QueryCalls" {
  let source = "s(\"bd\").ply(64)" + Array::make(14, ".degradeBy(0.1)").join("")
  let verdict = live(source)
  guard verdict is Refused(Unready(OverLimit(PlaybackBudget(detail)))) else {
    fail("expected query-work refusal for chained degradeBy draft")
  }
  assert_eq(detail.budget, @mini.PlaybackBudget::QueryWork)
  let report : @check.Report = { sample_rate: 48000, block_size: 128, verdict, }
  assert_true(
    report.to_json(path="work.mini")
    is {
      "accepted": False,
      "stage": "draft",
      "problem": {
        "kind": "over-limit",
        "limit": "budget-exceeded",
        "budget": "query-work",
        ..
      },
      ..
    },
  )
}

///|
test "check preserves dominant layer across .rev() placement on stacked layers" {
  let base =
    #|let a = s("bd").fast(1.5).ply(64);
    #|let b = s("sd").fast(2).ply(64);
    #|
  assert_true(live(base + "b.rev()") is Accepted(_, ..))
  guard live(base + "a.rev()")
    is Refused(Unready(OverLimit(PlaybackBudget(alone)))) else {
    fail("expected a.rev() alone to exceed events-per-block")
  }
  guard live(base + "a.rev() + b.rev()")
    is Refused(Unready(OverLimit(PlaybackBudget(direct)))) else {
    fail("expected a.rev() + b.rev() to exceed events-per-block")
  }
  guard live(base + "(a + b).rev()")
    is Refused(Unready(OverLimit(PlaybackBudget(shared)))) else {
    fail("expected (a + b).rev() to exceed events-per-block")
  }
  assert_eq(direct.budget, @mini.PlaybackBudget::EventsPerBlock)
  assert_eq(shared.budget, @mini.PlaybackBudget::EventsPerBlock)
  assert_eq(direct.usage, shared.usage)
  assert_eq(
    direct.heaviest[0].source,
    @mini.BudgetSource::Layer(section=None, name="a"),
  )
  assert_eq(
    shared.heaviest[0].source,
    @mini.BudgetSource::Layer(section=None, name="a"),
  )
  assert_eq(shared.heaviest[0].usage, direct.heaviest[0].usage)
  assert_eq(shared.heaviest[0].usage, alone.usage)
}

///|
test "check attributes named anonymous stacks to their binding names without branch collision" {
  let defs =
    #|let drums = s("bd, sd");
    #|let perc = s("hh, cp");
    #|
  guard live(defs + "drums.ply(48) + perc.ply(24)")
    is Refused(Unready(OverLimit(PlaybackBudget(direct)))) else {
    fail("expected drums.ply(48) + perc.ply(24) to exceed events-per-block")
  }
  guard live(defs + "drums.fast(1).ply(48) + perc.fast(1).ply(24)")
    is Refused(Unready(OverLimit(PlaybackBudget(neutral)))) else {
    fail("expected neutral fast(1) variant to exceed events-per-block")
  }
  assert_eq(direct.budget, @mini.PlaybackBudget::EventsPerBlock)
  assert_eq(direct.usage, neutral.usage)
  assert_eq(
    direct.heaviest[0].source,
    @mini.BudgetSource::Layer(section=None, name="drums"),
  )
  assert_eq(
    direct.heaviest[1].source,
    @mini.BudgetSource::Layer(section=None, name="perc"),
  )
  assert_eq(direct.heaviest[0].usage, neutral.heaviest[0].usage)
  assert_eq(direct.heaviest[1].usage, neutral.heaviest[1].usage)
}

///|
test "check collapses nested anonymous stacks onto outer branches without collision" {
  guard live("s(\"bd, sd\").ply(48) + s(\"hh, cp\").ply(24)")
    is Refused(Unready(OverLimit(PlaybackBudget(detail)))) else {
    fail("expected events-per-block refusal for nested anonymous stacks")
  }
  assert_eq(detail.budget, @mini.PlaybackBudget::EventsPerBlock)
  assert_eq(
    detail.heaviest[0].source,
    @mini.BudgetSource::StackBranch(section=None, index=1),
  )
  assert_eq(
    detail.heaviest[1].source,
    @mini.BudgetSource::StackBranch(section=None, index=2),
  )
  assert_true(
    detail.heaviest[0].usage is Measured(first) &&
    first > 193.0 &&
    first < 194.0,
  )
  assert_true(
    detail.heaviest[1].usage is Measured(second) &&
    second > 96.0 &&
    second < 97.0,
  )
}

///|
test "check preserves dominant layer across .every() boundary cost composition" {
  let defs =
    #|let a = s("bd").ply(64);
    #|let b = s("sd").fast(8).ply(64);
    #|
  assert_true(live(defs + "b") is Accepted(_, ..))
  guard live(defs + "a.every(2, slow(1.5))")
    is Refused(Unready(OverLimit(PlaybackBudget(alone)))) else {
    fail("expected a.every(2, slow(1.5)) alone to exceed events-per-block")
  }
  guard live(defs + "a.every(2, slow(1.5)) + b")
    is Refused(Unready(OverLimit(PlaybackBudget(combined)))) else {
    fail("expected a.every(2, slow(1.5)) + b to exceed events-per-block")
  }
  assert_eq(combined.budget, @mini.PlaybackBudget::EventsPerBlock)
  assert_eq(
    combined.heaviest[0].source,
    @mini.BudgetSource::Layer(section=None, name="a"),
  )
  assert_eq(combined.heaviest[0].usage, alone.usage)
}

///|
test "check reattributes anonymous branches inside mixed named stacks to their parent binding" {
  let source =
    #|let kick = s("bd");
    #|let snare = s("sd");
    #|let drums = stack(kick, s("hh").ply(64));
    #|let perc = stack(snare, s("cp").ply(64));
    #|drums + perc
  guard live(source) is Refused(Unready(OverLimit(PlaybackBudget(detail)))) else {
    fail("expected drums + perc to exceed events-per-block")
  }
  assert_eq(detail.budget, @mini.PlaybackBudget::EventsPerBlock)
  assert_eq(
    detail.heaviest[0].source,
    @mini.BudgetSource::Layer(section=None, name="perc"),
  )
  assert_eq(
    detail.heaviest[1].source,
    @mini.BudgetSource::Layer(section=None, name="drums"),
  )
  assert_true(
    detail.heaviest[0].usage is Measured(first) &&
    first > 128.0 &&
    first < 130.0,
  )
  assert_true(
    detail.heaviest[1].usage is Measured(second) &&
    second > 128.0 &&
    second < 130.0,
  )
}

///|
fn pad_stack(layers : Int32) -> String {
  let layer = "chord(\"Cmaj9\").s(\"pad\").attack(0.1).release(0.6).hpf(180).lpf(2400).gain(0.3).room(0.4)"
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
) -> (@check.Report, @mini.BudgetExceeded) raise {
  let verdict = live(source)
  guard verdict is Refused(Unready(OverLimit(PlaybackBudget(detail)))) else {
    fail("expected a playback budget refusal")
  }
  assert_eq(detail.budget, BlockReads)
  ({ sample_rate: 48000, block_size: 128, verdict, }, detail)
}

///|
test "check blames the heavier of two sections far over the read budget" {
  // One pad layer costs 1710 block reads. The 6/8 pair is the control: both
  // of its sections stay below the 16385 at which admission stops counting.
  let (_, control_first) = block_read_refusal(two_pad_sections(8, 6))
  let (_, control_second) = block_read_refusal(two_pad_sections(6, 8))
  for
    row in [
      (8, 6, "first", "13680", "1.7x"),
      (6, 8, "second", "13680", "1.7x"),
      (10, 14, "second", "23940", "2.9x"),
      (14, 10, "first", "23940", "2.9x"),
    ] {
    let (first, second, heavier, used, ratio) = row
    let (report, detail) = block_read_refusal(two_pad_sections(first, second))
    let text = report.to_lines(path="two.mini").join("\n")
    let label = "\{first}/\{second}: \{text}"
    let window = if heavier == "first" {
      control_first.window
    } else {
      control_second.window
    }
    assert_eq(detail.window, window, msg=label)
    assert_eq(detail.heaviest.length(), 5, msg=label)
    for i, share in detail.heaviest {
      assert_eq(
        share.source,
        @mini.BudgetSource::StackBranch(section=Some(heavier), index=i + 1),
        msg=label,
      )
    }
    assert_true(text.contains("(\{used} / 8192, \{ratio})"), msg=text)
    let json = report.to_json(path="two.mini")
    assert_true(
      json
      is {
        "problem": {
          "budget": "block-reads",
          "used": Number(n, ..),
          "heaviest": [{ "section": String(section), .. }, ..],
          ..
        },
        ..
      } &&
      n.to_int().to_string() == used &&
      section == heavier,
      msg=json.stringify(),
    )
  }
}

///|
test "check's block-read total follows every layer of a dense stack" {
  for layers in [6, 8, 10, 12, 14] {
    let (_, detail) = block_read_refusal(pad_stack(layers))
    assert_eq(detail.usage, Measured(1710.0 * layers.to_double()))
  }
}

///|
test "check counts every lap of a very short repeating song" {
  // A block spans more than 16385 laps from 1/1800000 on. The draft refuses
  // these songs, so its totals reach the report without being compiled.
  for row in [(900000, "20114"), (1800000, "40225"), (3600000, "80447")] {
    let (length, used) = row
    let verdict = live(
      "song(section(\"a\", 1/\{length}, s(\"bd\")), part(\"p\", \"a\")).repeat()",
    )
    guard verdict is Refused(Unready(OverLimit(PlaybackBudget(detail)))) else {
      fail("expected a playback budget refusal")
    }
    let report : @check.Report = {
      sample_rate: 48000,
      block_size: 128,
      verdict,
    }
    let text = report.to_lines(path="short.mini").join("\n")
    assert_true(text.contains("(\{used} / 256, "), msg=text)
    assert_eq(detail.budget, EventsPerBlock)
    assert_eq(detail.heaviest[0].usage, detail.usage)
    let json = report.to_json(path="short.mini")
    assert_true(
      json
      is {
        "problem": {
          "used": Number(total, ..),
          "heaviest": [{ "used": Number(share, ..), .. }],
          ..
        },
        ..
      } &&
      total == share &&
      total.ceil().to_int().to_string() == used,
      msg=json.stringify(),
    )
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
