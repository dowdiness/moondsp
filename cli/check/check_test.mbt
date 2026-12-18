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
  assert_eq(report.to_text(path="-"), "-:1:38: unclosed '('")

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
  assert_eq(nested_report.to_text(path="-"), "-:2:5: unclosed '('")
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
    report.to_text(path="mix.mini"),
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
  // Single-pattern expansion refusal.
  let pat_verdict = live("s(\"bd*60000\")")
  guard pat_verdict is Refused(Unready(OverLimit(PatternExpansion(pat_detail)))) else {
    fail("expected PatternExpansion refusal")
  }
  assert_eq(pat_detail.metric, Events)
  assert_eq(pat_detail.section, None)
  let pat_report : @check.Report = {
    sample_rate: 48000,
    block_size: 128,
    verdict: pat_verdict,
  }
  let pat_text = pat_report.to_text(path="dense.mini")
  assert_true(
    pat_text.contains(
      "dense.mini: playback source exceeds the query expansion limit (events: ",
    ),
  )
  assert_true(pat_text.contains("limit 256, "))
  let pat_json = pat_report.to_json(path="dense.mini")
  assert_true(
    pat_json
    is {
      "accepted": False,
      "stage": "draft",
      "problem": {
        "kind": "over-limit",
        "limit": "pattern-expansion",
        "metric": "events",
        "measured": Number(m, ..),
        "maximum": Number(256.0, ..),
        "message": String(msg),
        ..
      },
      ..
    } &&
    m > 256.0 &&
    msg.contains("events:"),
  )

  // Multi-section song expansion refusal names the heaviest section.
  let song_verdict = live(layered_song())
  guard song_verdict
    is Refused(Unready(OverLimit(ArrangementExpansion(song_detail)))) else {
    fail("expected ArrangementExpansion refusal")
  }
  assert_eq(song_detail.section, Some("a"))
  assert_eq(song_detail.metric, Events)
  let song_report : @check.Report = {
    sample_rate: 48000,
    block_size: 128,
    verdict: song_verdict,
  }
  let song_text = song_report.to_text(path="song.mini")
  assert_true(
    song_text.contains(
      "song.mini: section \"a\" exceeds the query expansion limit (events: ",
    ),
  )
  let song_json = song_report.to_json(path="song.mini")
  assert_true(
    song_json
    is {
      "accepted": False,
      "stage": "draft",
      "problem": {
        "kind": "over-limit",
        "limit": "arrangement-expansion",
        "metric": "events",
        "measured": Number(sm, ..),
        "maximum": Number(256.0, ..),
        "section": "a",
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
  guard verdict is Refused(Unready(OverLimit(PatternExpansion(detail)))) else {
    fail("expected PatternExpansion refusal")
  }
  assert_eq(detail.metric, Magnitude)
  assert_eq(detail.section, Some("glitch_bloom"))
  assert_eq(detail.layer, Some("melody"))
  let report : @check.Report = { sample_rate: 48000, block_size: 128, verdict, }
  let text = report.to_text(path="bloom.mini")
  assert_true(
    text.contains(
      "bloom.mini: section \"glitch_bloom\" (layer \"melody\") exceeds the query expansion limit (time precision: ",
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
        "limit": "pattern-expansion",
        "metric": "magnitude",
        "section": "glitch_bloom",
        "layer": "melody",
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
