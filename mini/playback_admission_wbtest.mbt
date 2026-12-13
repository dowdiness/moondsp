///|
test "query costs cover phase edges full-cycle slots and future callbacks" {
  let sources = [
    "note(\"60*16 ~ 64(3,8)\").slow(2)", "note(\"60 64\").every(1000000,fast(16))",
    "chord(\"C G7\").jux(rev()).gain(0.5)", "stack(note(\"60 64\").fast(3),note(\"67\").slow(2)).rev()",
  ]
  let starts = [
    @time.Rational::from_int(0),
    @time.Rational(999L, 1000L),
    @time.Rational::from_int(999999),
    @time.Rational::from_int(1000000),
  ]
  let widths = [@time.Rational(1L, 1000L), @time.Rational(1L, 8L)]
  for source in sources {
    let doc = parse_doc(source)
    let pat = doc.lower().pat()
    for start in starts {
      for width in widths {
        let events = pat.query(@pattern.TimeSpan(start, start + width))
        assert_true(
          events.length().to_double() <=
          doc.query_cost(width.to_double()).events,
        )
      }
    }
  }
}

///|
test "notation modifier chains and exact time factor growth reject before lowering" {
  let window = calibrated_window()
  // Each modifier wraps the step once more, so a long chain is too deep.
  let source = "note(\"60" + Array::make(1000, "*1").join("") + "\")"
  assert_true(
    parse_play_source(source, query_window=window)
    is Err(OverLimit(Nesting(32))),
  )
  assert_true(
    parse_play_source("note(\"60/1000000000/1000000000\")", query_window=window)
    is Err(OverLimit(PatternExpansion(_))),
  )
  // A rhythm without pulses silences the step, so nothing queries the
  // replicated times it masks.
  let masked = "note(\"60" + Array::make(8, "*1000000000").join("") + "(0,1)\")"
  assert_true(parse_play_source(masked, query_window=window) is Ok(_))
}

///|
test "a chain of definitions too deep to query is refused without exhausting the stack" {
  let chain = StringBuilder()
  chain.write_string("let a0=note(\"60\");")
  for i in 1..<420 {
    chain.write_string("let a\{i}=a\{i - 1}.rev();")
  }
  chain.write_string("a419")
  assert_true(
    parse_play_source(chain.to_string(), query_window=calibrated_window())
    is Err(OverLimit(PatternExpansion(_))),
  )
}

///|
test "block comments cannot hide recursive syntax from playback admission" {
  let window = calibrated_window()
  for depth in [40, 2000] {
    let source = "/* // */ " +
      Array::make(depth, "(").join("") +
      "note(\"60\")" +
      Array::make(depth, ")").join("")
    assert_true(parse_play_source(source, query_window=window) is Err(_))
  }
  let harmless = "/* " + Array::make(40, "(\"//").join("") + " */ note(\"60\")"
  assert_true(parse_play_source(harmless, query_window=window) is Ok(_))
}

///|
test "unterminated comments never publish a valid source prefix" {
  for suffix in ["/*", "/* ", "/* x"] {
    let source = "bpm(120); note(\"64\") " + suffix
    assert_true(parse_play_source(source) is Err(_))
    assert_true(
      parse_play_source(source, query_window=calibrated_window()) is Err(_),
    )
    assert_true(
      (Ok(parse("note(\"64\") " + suffix)) catch { e => Err(e) }) is Err(_),
    )
    assert_true(
      (Ok(parse_doc("note(\"64\") " + suffix)) catch { e => Err(e) }) is Err(_),
    )
  }
}

///|
test "bounded recursive descent rejects depth itself" {
  let source = Array::make(2000, "(").join("") +
    "note(\"60\")" +
    Array::make(2000, ")").join("")
  let parser = Parser(source, catalog=@sound.Catalog::standard())
  let rejected = try parser.parse_syntax_expr() catch {
    problem => problem == OverLimit(Nesting(32))
  } noraise {
    _ => false
  }
  assert_true(rejected)
}

///|
/// An event with its controls in key order: which merge set a key first
/// does not change the event.
fn admission_event_text(event : @pattern.Event[@score.ScoreEvent]) -> String {
  let controls = [
    match event.value.sound {
      Hit(drum) => "hit=\{drum.name()}"
      Note(instrument, pitch~) => "\{instrument.name()}=\{pitch}"
      Play(sample, pitch~) => "\{sample.name()}=\{pitch}"
    },
  ]
  event.value.controls.each((key, value) => controls.push("\{key}=\{value}"))
  controls.sort()
  let whole = match event.whole {
    Some(span) => span.to_string()
    None => "-"
  }
  "\{whole} \{event.part} \{controls.join(",")}"
}

///|
test "generated transform compositions respect their query cost and preserve output" {
  let atoms = [
    "note(\"60 64\")", "note(\"60*2 ~\")", "chord(\"C G7\").slow(2)", "stack(note(\"60\"),note(\"67\"))",
  ]
  let transforms = [
    ".fast(2)", ".slow(2)", ".rev()", ".every(3,fast(2))", ".jux(rev())", ".gain(0.5)",
    ".gate(0.5)", ".lpf(1200,0.7)",
  ]
  let starts = [
    @time.Rational(-1L, 16L),
    @time.Rational(999L, 1000L),
    @time.Rational::from_int(3),
    @time.Rational::from_int(1000000),
  ]
  let widths = [@time.Rational(1L, 1000L), @time.Rational(1L, 8L)]
  for atom in atoms {
    for first in transforms {
      for second in transforms {
        let source = atom + first + second
        let ordinary = parse(source)
        let bounded = parse_play_source(
          source,
          query_window=@pattern.QueryWindow::from_span(@time.Rational(1L, 8L)).unwrap(),
        ).unwrap()
        guard bounded.body() is Pattern(doc) else { fail("expected pattern") }
        let snapshot = doc.lower()
        for start in starts {
          for width in widths {
            let arc = @pattern.TimeSpan(start, start + width)
            let events = ordinary.query(arc)
            assert_true(
              events.length().to_double() <=
              doc.query_cost(width.to_double()).events,
            )
            assert_eq(
              snapshot.pat().query(arc).map(admission_event_text),
              events.map(admission_event_text),
            )
          }
        }
      }
    }
  }
}

///|
test "sequential song sections are admitted one occurrence at a time" {
  let window = @pattern.QueryWindow::from_span(@time.Rational::from_int(1)).unwrap()
  let sections = [
    for name in ["bd", "sd", "hh", "cp", "oh"] => {
      "section(\"\{name}\",4,s(\"\{name}*64\"))"
    }
  ]
  let parts = [
    for name in ["bd", "sd", "hh", "cp", "oh"] => {
      "part(\"p\{name}\",\"\{name}\")"
    }
  ]
  let song = "song(" + sections.join(",") + "," + parts.join(",") + ")"
  assert_true(parse_play_source(song, query_window=window) is Ok(_))
  let draft = Draft(song)
  assert_true(draft.check_playback_within(window) is Ok(_))
  // Occurrences that sound together are still bounded together.
  let layered = "song(" +
    sections.join(",") +
    "," +
    parts.map(part => part.replace(old=")", new=",0)")).join(",") +
    ")"
  assert_true(
    parse_play_source(layered, query_window=window)
    is Err(OverLimit(ArrangementExpansion(_))),
  )
  // The editor reports the player's rejection before Play is pressed.
  guard draft.edit(
      EditTransaction(base=draft.state().version(), edits=[
        TextEdit(from=0, to=song.length(), inserted=layered),
      ]),
    )
    is Ok(state) else {
    fail("edit")
  }
  guard state.diagnostic() is Some(diagnostic) else {
    fail("expected admission diagnostic")
  }
  assert_true(diagnostic.problem() is OverLimit(ArrangementExpansion(_)))
  assert_true(draft.prepare_playback() is Err(_))
  // A Draft that learns its player later reports the same, at the same version.
  let late = Draft(layered)
  let unchecked = late.state()
  assert_true(unchecked.diagnostic() is None)
  assert_true(late.check_playback_within(window) is Err(_))
  let checked = late.state()
  assert_eq(checked.version(), unchecked.version())
  assert_true(checked.diagnostic() is Some(_))
  assert_true(late.prepare_playback() is Err(_))
}

///|
/// The 2/45-cycle window these admission bounds are calibrated against.
fn calibrated_window() -> @pattern.QueryWindow {
  @pattern.QueryWindow::from_span(@time.Rational(2L, 45L)).unwrap()
}

///|
/// `steps` four times over, as one flat sequence.
fn flat_spelling(steps : Array[String]) -> String {
  steps.map(group => Array::make(4, group).join(" ")).join(" ")
}

///|
test "nested and flat spellings of the same events get the same event bound" {
  let groups = ["f4 ab4 c5 g5", "f4 ab4 db5 f5", "e4 g4 c5 e5", "f4 ab4 c5 f5"]
  let nested = "note(\"" +
    groups.map(group => "[\{group}]*4").join(" ") +
    "\").slow(4)"
  let flat = "note(\"" + flat_spelling(groups) + "\").slow(4)"
  let nested_doc = parse_doc(nested)
  let flat_doc = parse_doc(flat)
  let span = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    @time.Rational::from_int(4),
  )
  assert_eq(
    nested_doc.lower().pat().query(span).map(admission_event_text),
    flat_doc.lower().pat().query(span).map(admission_event_text),
  )
  for width in [1.0 / 90.0, 2.0 / 45.0] {
    let nested_events = nested_doc.query_cost(width).events
    let flat_events = flat_doc.query_cost(width).events
    assert_true(nested_events <= 2.0 * flat_events)
    assert_true(flat_events <= 2.0 * nested_events)
  }
}

///|
test "a repeating song of nested arpeggios plays and an alias DAG does not" {
  let arpeggio = "note(\"[f4 ab4 c5 g5]*4 [f4 ab4 db5 f5]*4 [e4 g4 c5 e5]*4 [f4 ab4 c5 f5]*4\").slow(4)"
  let parts = [
    arpeggio,
    arpeggio + ".gain(0.5)",
    "note(\"[f2 f2]*4 [db2 db2]*4 [c2 c2]*4 [f2 f2]*4\").slow(4)",
    "s(\"[bd ~ sd ~]*2\")",
    "s(\"[hh hh]*8\")",
    "note(\"[f5 ~ ab5 ~]*2 [g5 ~ f5 ~]*2\").slow(2)",
    "note(\"[c4 eb4 g4]*2\").slow(2)",
  ]
  let body = "stack(" + parts.join(",") + ")"
  let song = "song(section(\"a\",4,\{body}),section(\"b\",4,\{body})," +
    "part(\"a1\",\"a\"),part(\"b1\",\"b\")).repeat()"
  let window = @pattern.QueryWindow::from_span(@time.Rational(1L, 90L)).unwrap()
  assert_true(parse_play_source(song, query_window=window) is Ok(_))
  // Each definition doubles the one before: 2^40 events per cycle.
  let dag = StringBuilder()
  dag.write_string("let a0=note(\"60\");")
  for i in 1..<40 {
    dag.write_string("let a\{i}=stack(a\{i - 1},a\{i - 1}.fast(2));")
  }
  dag.write_string("a39")
  assert_true(
    parse_play_source(dag.to_string(), query_window=window)
    is Err(OverLimit(PatternExpansion(_))),
  )
}

///|
test "prop: a Draft and the wire input of its text play the same, or refuse with the same problem" {
  let layers = ["bd", "sd", "hh", "cp", "oh"]
  let costly = "song(" +
    layers.map(name => "section(\"\{name}\",4,s(\"\{name}*64\"))").join(",") +
    "," +
    layers.map(name => "part(\"p\{name}\",\"\{name}\",0)").join(",") +
    ")"
  let texts = [
    "note(\"60 [64 67]\")", "bpm(90);\ns(\"bd sd\")", "song(section(\"a\",2,note(\"60\")),part(\"x\",\"a\"),part_id(\"i\",\"y\",\"a\"))",
    "song(section(\"a\",1,s(\"bd\")),part(\"p\",\"a\")).repeat()", "s(\"bd\"", "song(",
    costly,
  ]
  let windows = [
    calibrated_window(),
    @pattern.QueryWindow::from_span(@time.Rational::from_int(1)).unwrap(),
  ]
  @qc.quick_check(
    @qc.forall(
      @cqc.elements(texts).zip(
        @cqc.int_range(0, windows.length(), inclusive=false),
      ),
      t => {
        let (text, w) = t
        let window = windows[w]
        let input = PlaybackInput::text(text) catch { _ => return false }
        let wire : Result[Playable, SourceProblem] = try
          input.playable_within(window)
        catch {
          problem => Err(problem)
        } noraise {
          playable => Ok(playable)
        }
        let draft = Draft(text) catch { _ => return false }
        match (draft.check_playback_within(window), wire) {
          (Ok(a), Ok(b)) =>
            a.outline() == b.outline() &&
            a.bpm() == b.bpm() &&
            a.window().span() == window.span() &&
            b.window().span() == window.span() &&
            repeats(a) == repeats(b)
          (Err(diagnostic), Err(problem)) => diagnostic.problem() == problem
          _ => false
        }
      },
    ),
    max_success=40,
  )
}

///|
fn repeats(playable : Playable) -> Bool? {
  match playable.material() {
    Loop(_) => None
    Song(_, repeat) => Some(repeat)
  }
}

///|
test "MergeControl provider magnitude is rejected by playback admission" {
  let window = calibrated_window()
  let source = "note(\"~ 60\").gain(\"[0.5 0.5]/1073741824/1073741824/16\")"
  assert_true(
    parse_play_source(source, query_window=window)
    is Err(OverLimit(PatternExpansion(_))),
  )
}

///|
test "chained gain MergeControl admits and lowers without bus explosion" {
  let window = calibrated_window()
  let source = "note(\"60\")" + Array::make(25, ".gain(0.5)").join("")
  let playable = parse_play_source(source, query_window=window).unwrap()
  guard playable.body() is Pattern(doc) else { fail("expected pattern") }
  let events = doc
    .lower()
    .pat()
    .query(
      @pattern.TimeSpan(
        @time.Rational::from_int(0),
        @time.Rational::from_int(1),
      ),
    )
  assert_eq(events.length(), 1)
  guard events[0].value.controls.get(@control.Gain) is Some(gain) else {
    fail("expected gain control")
  }
  assert_true((gain - 1.0 / (1L << 25).to_double()).abs() < 1.0e-12)
}

///|
test "large slow factor that would overflow clock-scaled Rational is rejected at admission" {
  let window = calibrated_window()
  let source = parse_play_source("note(\"60\").every(2, slow(999999937))").unwrap()
  let rejected = try {
    ignore(source.admit(window))
    false
  } catch {
    problem => problem is OverLimit(PatternExpansion(_))
  }
  assert_true(rejected)
  assert_true(
    parse_play_source(
      "note(\"60\").every(2, slow(999999937))",
      query_window=window,
    )
    is Err(OverLimit(PatternExpansion(_))),
  )
  // A modest slow factor still fits well within the clock-scaled Int64 budget.
  assert_true(
    parse_play_source("note(\"60\").every(2, slow(1000))", query_window=window)
    is Ok(_),
  )
}

///|
fn coprime_song_source(
  denominators : Array[Int32],
  body~ : String = "s(\"bd\")",
) -> String {
  let sections = denominators.mapi((i, den) => {
    "section(\"s\{i}\",1/\{den},\{body})"
  })
  let parts = denominators.mapi((i, _) => "part(\"p\{i}\",\"s\{i}\")")
  "song(" + sections.join(",") + "," + parts.join(",") + ")"
}

///|
test "coprime section lengths whose denominator LCM exceeds magnitude limit are rejected at admission" {
  let window = calibrated_window()
  // 12 coprime sections (1/3 .. 1/41, end = 169941130770676/152125131763605)
  let twelve_primes = [3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41]
  let twelve_source = coprime_song_source(twelve_primes)
  assert_true(
    parse_play_source(twelve_source, query_window=window)
    is Err(OverLimit(ArrangementExpansion(_))),
  )
  let draft = Draft(twelve_source)
  assert_true(
    draft.check_playback_within(window) is Err(diagnostic) &&
    diagnostic.problem() is OverLimit(ArrangementExpansion(_)),
  )
  // 12 sections ending at 1/37 (1/2, 1/3, ..., 1/37)
  let twelve_to_37 = [2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37]
  assert_true(
    parse_play_source(coprime_song_source(twelve_to_37), query_window=window)
    is Err(OverLimit(ArrangementExpansion(_))),
  )
  // 16 coprime sections would overflow Int64 during Song construction itself.
  let sixteen_primes = [
    3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53, 59,
  ]
  assert_true(
    parse_play_source(coprime_song_source(sixteen_primes), query_window=window)
    is Err(OverLimit(ArrangementExpansion(_))),
  )
  // Modest coprime sections whose LCM fits within PLAYBACK_MAGNITUDE_LIMIT are admitted.
  let modest = [3, 5, 7, 11, 13]
  assert_true(
    parse_play_source(coprime_song_source(modest), query_window=window) is Ok(_),
  )
}

///|
test "single-pattern expansion refusals report metric, measured value, and limit" {
  let window = calibrated_window()
  // Dense pattern exceeding event budget.
  let dense = "s(\"bd*10000\")"
  guard parse_play_source(dense, query_window=window)
    is Err(OverLimit(PatternExpansion(event_detail)) as event_problem) else {
    fail("expected PatternExpansion for dense pattern")
  }
  assert_eq(event_detail.metric, Events)
  assert_eq(event_detail.limit, MAX_EVENTS_PER_QUERY.to_double())
  assert_eq(event_detail.section, None)
  guard event_detail.measured is Some(measured_events) else {
    fail("expected measured events")
  }
  assert_true(measured_events > MAX_EVENTS_PER_QUERY.to_double())
  let event_msg = event_problem.message()
  assert_true(
    event_msg.contains(
      "playback source exceeds the query expansion limit (events: ",
    ),
  )
  assert_true(event_msg.contains("limit 256, "))
  assert_true(event_msg.contains("x)"))

  // Deep let chain exceeding query depth budget.
  let chain = StringBuilder()
  chain.write_string("let a0=note(\"60\");")
  for i in 1..<80 {
    chain.write_string("let a\{i}=a\{i - 1}.rev();")
  }
  chain.write_string("a79")
  guard parse_play_source(chain.to_string(), query_window=window)
    is Err(OverLimit(PatternExpansion(depth_detail)) as depth_problem) else {
    fail("expected PatternExpansion for deep chain")
  }
  assert_eq(depth_detail.metric, Depth)
  assert_eq(depth_detail.limit, PLAYBACK_DEPTH_LIMIT.to_double())
  assert_eq(depth_detail.section, None)
  let depth_msg = depth_problem.message()
  assert_true(depth_msg.contains("query depth: "))
  assert_true(depth_msg.contains("limit 64, "))

  // Huge slowdown factor exceeding exact-time magnitude budget.
  guard parse_play_source(
      "note(\"60/1000000000/1000000000\")",
      query_window=window,
    )
    is Err(OverLimit(PatternExpansion(mag_detail)) as mag_problem) else {
    fail("expected PatternExpansion for magnitude overflow")
  }
  assert_eq(mag_detail.metric, Magnitude)
  assert_eq(mag_detail.limit, PLAYBACK_MAGNITUDE_LIMIT)
  assert_eq(mag_detail.section, None)
  let mag_msg = mag_problem.message()
  assert_true(mag_msg.contains("time precision: "))
  assert_true(mag_msg.contains("limit 10000000"))
}

///|
test "multi-section song expansion refusal names the heaviest section and bound" {
  let window = calibrated_window()
  // "intro" is light, "drift" is medium, and "aurora" is heaviest; overlapping
  // parts push the arrangement over the block budget and should report "aurora".
  let source =
    #|song(
    #|  section("intro", 4, s("bd ~ sd ~")),
    #|  section("drift", 4, s("hh*32")),
    #|  section("aurora", 4, s("bd*512")),
    #|  part("p1", "intro", 0),
    #|  part("p2", "drift", 0),
    #|  part("p3", "aurora", 0),
    #|  part("p4", "aurora", 0),
    #|  part("p5", "aurora", 0),
    #|  part("p6", "aurora", 0),
    #|  part("p7", "aurora", 0),
    #|  part("p8", "aurora", 0),
    #|  part("p9", "aurora", 0),
    #|  part("p10", "aurora", 0),
    #|  part("p11", "aurora", 0),
    #|  part("p12", "aurora", 0),
    #|  part("p13", "aurora", 0),
    #|  part("p14", "aurora", 0),
    #|  part("p15", "aurora", 0),
    #|  part("p16", "aurora", 0)
    #|)
  guard parse_play_source(source, query_window=window)
    is Err(OverLimit(ArrangementExpansion(detail)) as problem) else {
    fail("expected ArrangementExpansion for multi-section song")
  }
  assert_eq(detail.section, Some("aurora"))
  guard detail.measured is Some(measured) else {
    fail("expected measured cost")
  }
  assert_true(measured > detail.limit)
  let msg = problem.message()
  assert_true(
    msg.contains("section \"aurora\" exceeds the query expansion limit ("),
  )
  assert_true(msg.contains("limit "))
  assert_true(msg.contains("x)"))

  // A single section whose own layer alone exceeds a block names that section.
  let heavy_section = "song(section(\"intro\", 4, s(\"bd\")), section(\"solo\", 4, s(\"bd*10000\")), part(\"p1\", \"intro\"), part(\"p2\", \"solo\"))"
  guard parse_play_source(heavy_section, query_window=window)
    is Err(OverLimit(PatternExpansion(solo_detail)) as solo_problem) else {
    fail("expected PatternExpansion for oversized section")
  }
  assert_eq(solo_detail.section, Some("solo"))
  assert_eq(solo_detail.metric, Events)
  assert_true(
    solo_problem
    .message()
    .contains("section \"solo\" exceeds the query expansion limit (events: "),
  )
}

///|
test "ExpansionDetail formatting handles NaN, Inf, zero limits, and extreme bounds safely" {
  let nan = 0.0 / 0.0
  let inf = 1.0 / 0.0
  // NaN measured or limit must never format as "0" or "0.0x".
  assert_eq(format_ratio(nan, 256.0), None)
  assert_eq(format_ratio(512.0, nan), None)
  assert_eq(format_ratio(512.0, inf), None)
  assert_eq(format_ratio(inf, 256.0), None)
  assert_eq(format_ratio(512.0, 0.0), None)
  assert_eq(format_ratio(512.0, -10.0), None)
  assert_eq(format_ratio(128.0, 256.0), None)
  assert_eq(format_ratio(256.0, 256.0), Some("1.0x"))
  assert_eq(format_ratio(256000.0, 256.0), None)
  // Large negative values must not overflow Int64.
  assert_eq(format_bound_number(nan), nan.to_string())
  assert_eq(format_bound_number(-1.0e20), (-1.0e20).to_string())
  assert_eq(format_bound_number(1.0e20), 1.0e20.to_string())
  let nan_problem = SourceProblem::OverLimit(
    PatternExpansion({
      metric: Events,
      measured: Some(nan),
      limit: 256.0,
      section: None,
      layer: None,
    }),
  )
  assert_true(!nan_problem.message().contains("0.0x"))
  assert_true(nan_problem.message().contains("NaN"))
  // Fill sections report their section name when exceeding the expansion limit.
  let fill_song = "song(section(\"a\", 4, s(\"bd\")), section(\"fill.heavy\", 2, s(\"bd*10000\")), part(\"p1\", \"a\", 0), part(\"p2\", \"a\", 8), fill(\"gap\", \"fill.heavy\"))"
  guard parse_play_source(fill_song, query_window=calibrated_window())
    is Err(OverLimit(PatternExpansion(fill_detail))) else {
    fail("expected PatternExpansion for oversized fill section")
  }
  assert_eq(fill_detail.section, Some("fill.heavy"))
}

///|
test "ten-to-twelve layer multi-section songs are admitted while pathological songs are rejected (issue 383)" {
  let defs =
    #|bpm(108);
    #|let pad = chord("Bm9 Gmaj7 Dmaj9 A6").slow(8).s("pad").attack(2.5).release(4).gain(0.22).lpf(sine.range(500, 2200).slow(8), 1.2).room(0.7);
    #|let sub = note("B1@3 B1@3 B1@2").s("bass").gain(0.5).lpf(380);
    #|let sub_chords = note("B1@3 B1@3 B1@2 G1@3 G1@3 G1@2 D2@3 D2@3 D2@2 A1@3 A1@3 A1@2").slow(4).s("bass").gain(0.5).lpf(380);
    #|let mb = note("B4 F#5 D5 [A4 C#5] F#5 E5 B4 D5").s("mbira_b4").gain(0.4).pan(sine.range(-0.6, 0.6).slow(4)).room(0.35);
    #|let mb2 = note("F#5 ~ A5 E5 ~ C#6").s("mbira_fs5").slow(2).gain(0.28).pan(-0.4).room(0.5);
    #|let swell = s("~ kalimba_g5 ~ ~").slow(2).speed(-1).gain(0.3).room(0.6);
    #|let grain = note("F#4*8").s("piano_c4").begin("0 0.05 0.1 0.02 0.08 0.01 0.06 0.03").end(0.14).gain("0.25 0.1 0.18 0.08").pan("-0.7 0.7").degradeBy(0.4).room(0.3);
    #|let keys = note("F#5@3 E5 D5@2 ~@2 A5@3 F#5 B4@4").slow(4).s("piano_c4").gain(0.3).room(0.6);
    #|let ping = s("~ ping ~ ~ ~ ~ ping ~").slow(2).gain(0.12).pan(sine.range(-0.8, 0.8).slow(4)).room(0.8);
    #|let kick = s("bd ~ ~ bd ~ bd ~ ~").gain(0.4);
    #|let hats = s("hh*8").gain("0.1 0.04 0.07 0.03");
    #|let clap = s("~ ~ cp ~ ~ ~ cp ~").gain(0.1).room(0.5);
    #|let dust = s("burst(3,8,2)").gain(0.07).pan(sine.range(-1, 1).fast(2));
    #|let beat = stack(kick, hats, clap, dust);
    #|let stab = chord("~ Bm9@3 ~@4 ~ Gmaj7@3 ~@4 ~ Dmaj9@3 ~@4 ~ A6@3 ~@4").slow(8).s("pluck").gain(0.2).lpf(1400, 3).pan(0.3).room(0.75);
    #|let hats16 = s("[hh*16]?").gain("0.1 0.04 0.07 0.03").gate(0.5);
  let song_11 = defs +
    (
      #|
      #|song(
      #|  section("ice", 4, stack(pad, swell, ping)),
      #|  section("thaw", 8, stack(pad, mb, ping, grain.gain(0.12))),
      #|  section("drift", 8, stack(pad, mb, mb2, sub_chords, beat, stab)),
      #|  section("void", 8, stack(pad, keys, grain, swell, ping)),
      #|  section("aurora", 8, stack(pad, mb, mb2, keys, sub_chords, beat, grain, stab)),
      #|  section("north", 4, stack(pad, mb.slow(2), keys, swell).fadeOut(4)),
      #|  part("p1", "ice"),
      #|  part("p2", "thaw"),
      #|  part("p3", "drift"),
      #|  part("p4", "void"),
      #|  part("p5", "aurora"),
      #|  part("p6", "north")
      #|)
    )
  let song_12 = defs +
    (
      #|
      #|song(
      #|  section("ice", 4, stack(pad, swell, ping)),
      #|  section("thaw", 8, stack(pad, mb, ping, grain.gain(0.12))),
      #|  section("drift", 8, stack(pad, mb, mb2, sub_chords, beat, stab)),
      #|  section("void", 8, stack(pad, keys, grain, swell, ping)),
      #|  section("aurora", 8, stack(pad, mb, mb2, keys, sub_chords, beat, grain, stab, hats16)),
      #|  section("north", 4, stack(pad, mb.slow(2), keys, swell).fadeOut(4)),
      #|  part("p1", "ice"),
      #|  part("p2", "thaw"),
      #|  part("p3", "drift"),
      #|  part("p4", "void"),
      #|  part("p5", "aurora"),
      #|  part("p6", "north")
      #|)
    )
  let browser_window = @pattern.QueryWindow::from_span(@time.Rational(1L, 90L)).unwrap()
  for window in [browser_window, calibrated_window()] {
    assert_true(parse_play_source(song_11, query_window=window) is Ok(_))
    assert_true(
      parse_play_source(song_11 + ".repeat()", query_window=window) is Ok(_),
    )
    assert_true(parse_play_source(song_12, query_window=window) is Ok(_))
    assert_true(
      parse_play_source(song_12 + ".repeat()", query_window=window) is Ok(_),
    )
  }
  // Stacking 4 overlapping copies of aurora simultaneously still exceeds the
  // block work budget and names "aurora".
  let overlapping = defs +
    (
      #|
      #|song(
      #|  section("aurora", 8, stack(pad, mb, mb2, keys, sub_chords, beat, grain, stab)),
      #|  part("p1", "aurora", 0),
      #|  part("p2", "aurora", 0),
      #|  part("p3", "aurora", 0),
      #|  part("p4", "aurora", 0)
      #|)
    )
  guard parse_play_source(overlapping, query_window=browser_window)
    is Err(OverLimit(ArrangementExpansion(detail))) else {
    fail("expected ArrangementExpansion for 4 overlapping aurora occurrences")
  }
  assert_eq(detail.section, Some("aurora"))
  assert_eq(detail.metric, Work)
  // A repeating song whose total duration is shorter than one block still
  // multiplies by the number of repetitions a block can cover.
  let short_once = "song(section(\"tiny\", 1/100, s(\"bd*1024\")), part(\"p1\", \"tiny\"))"
  assert_true(
    parse_play_source(short_once, query_window=calibrated_window()) is Ok(_),
  )
  assert_true(
    parse_play_source(
      short_once + ".repeat()",
      query_window=calibrated_window(),
    )
    is Err(OverLimit(ArrangementExpansion(_))),
  )
}

///|
test "exact_arrangement_peak handles half-open boundary ties and 128 repeating occurrences" {
  let w = @time.Rational::from_int(1)
  // [0, 1) and [2, 3) with window_span = 1: open_start(B) = 2 - 1 = 1 == end_(A).
  // No half-open window [t, t + 1) can intersect both, so peak is 150, not 300.
  let separated : Array[OccurrenceCost] = [
    {
      section_name: Some("a"),
      start: @time.Rational::from_int(0),
      end_: @time.Rational::from_int(1),
      events: 150.0,
      work: 1000.0,
      depth: 4,
      magnitude: 1.0,
      heaviest_doc: None,
    },
    {
      section_name: Some("b"),
      start: @time.Rational::from_int(2),
      end_: @time.Rational::from_int(3),
      events: 150.0,
      work: 1000.0,
      depth: 4,
      magnitude: 1.0,
      heaviest_doc: None,
    },
  ]
  guard exact_arrangement_peak(separated, @time.Rational::from_int(3), false, w)
    is Some(((peak_events, _), (peak_work, _))) else {
    fail("expected exact peak")
  }
  assert_eq(peak_events, 150.0)
  assert_eq(peak_work, 1000.0)
  // 128 distinct sequential occurrences with repeating=true and small window:
  // at most 2 adjacent occurrences overlap any window (including wrap-around).
  let many = Array::makei(128, i => {
    section_name: Some("s\{i}"),
    start: @time.Rational::from_int(i),
    end_: @time.Rational::from_int(i + 1),
    events: 10.0,
    work: 50.0,
    depth: 4,
    magnitude: 1.0,
    heaviest_doc: None,
  })
  guard exact_arrangement_peak(
      many,
      @time.Rational::from_int(128),
      true,
      @time.Rational(1L, 90L),
    )
    is Some(((many_events, _), (many_work, _))) else {
    fail("expected exact peak for 128 repeating occurrences")
  }
  assert_eq(many_events, 20.0)
  assert_eq(many_work, 100.0)
}

///|
test "issue 515: arbitrary decimal .gate(...) never inflates time precision" {
  let window = calibrated_window()
  let base_doc = parse_doc("note(\"C4@4 D4@4 E4@4 F4@4\").slow(8)")
  let base_magnitude = base_doc.query_cost(window.span().to_double()).magnitude
  for ratio in ["0.88", "0.65", "0.123456"] {
    let gated_doc = parse_doc(
      "note(\"C4@4 D4@4 E4@4 F4@4\").slow(8).gate(\{ratio})",
    )
    assert_eq(
      gated_doc.query_cost(window.span().to_double()).magnitude,
      base_magnitude,
    )
    let source =
      $|let beat = s("bd ~ sd ~") + s("hh*8").gain(0.25);
      $|let melody = note("C4@4 D4@4 E4@4 F4@4 G4@4 A4@4 B4@4 C5@4 C4@4 D4@4 E4@4 F4@4 G4@4 A4@4 B4@4 C5@4")
      $|  .slow(8)
      $|  .lpf(sine.range(400, 2000).slow(8))
      $|  .gain(sine.range(0.5, 1.0).slow(8))
      $|  .pan(sine.range(-0.5, 0.5).slow(16))
      $|  .gate(\{ratio});
      $|song(
      $|  section("glitch_bloom", 8, beat + melody),
      $|  part("p1", "glitch_bloom")
      $|)
    assert_true(parse_play_source(source, query_window=window) is Ok(_))
  }
}

///|
test "issue 515: time-precision and expansion refusals identify the offending layer" {
  let window = calibrated_window()

  // 1. Named let layer inside a stacked section exceeding time precision.
  let stacked_section =
    #|let beat = s("bd ~ sd ~");
    #|let bass = note("C2 G1").slow(2);
    #|let melody = note("C4@4 D4@4 E4@4 F4@4 G4@4 A4@4 B4@4 C5@4 C4@4 D4@4 E4@4 F4@4 G4@4 A4@4 B4@4 C5@4")
    #|  .slow(8)
    #|  .lpf(sine.range(400, 2000).slow(8))
    #|  .gain(sine.range(0.5, 1.0).slow(8))
    #|  .pan(sine.range(-0.5, 0.5).slow(16))
    #|  .fast(1.37);
    #|song(
    #|  section("glitch_bloom", 8, beat + bass + melody),
    #|  part("p1", "glitch_bloom")
    #|)
  guard parse_play_source(stacked_section, query_window=window)
    is Err(OverLimit(PatternExpansion(detail)) as problem) else {
    fail("expected PatternExpansion for over-precision melody layer")
  }
  assert_eq(detail.metric, Magnitude)
  assert_eq(detail.section, Some("glitch_bloom"))
  assert_eq(detail.layer, Some("melody"))
  let msg = problem.message()
  assert_true(
    msg.contains(
      "section \"glitch_bloom\" (layer \"melody\") exceeds the query expansion limit (time precision: ",
    ),
  )

  // 2. Mix wrapper (`let mix = (beat + melody).gain(0.8);`) delegates to `melody`.
  let wrapped_mix =
    #|let beat = s("bd ~ sd ~");
    #|let melody = note("C4/1000000000/1000000000");
    #|let mix = (beat + melody).gain(0.8);
    #|song(
    #|  section("glitch_bloom", 8, mix),
    #|  part("p1", "glitch_bloom")
    #|)
  guard parse_play_source(wrapped_mix, query_window=window)
    is Err(OverLimit(PatternExpansion(mix_detail))) else {
    fail("expected PatternExpansion for wrapped mix")
  }
  assert_eq(mix_detail.section, Some("glitch_bloom"))
  assert_eq(mix_detail.layer, Some("melody"))

  // 3. Transform on an innocent motif blames the outer layer (`melody`), not `motif`.
  let transformed_motif =
    #|let beat = s("bd ~ sd ~");
    #|let motif = note("C4 D4");
    #|let melody = motif.slow(8).fast(10000000);
    #|song(
    #|  section("glitch_bloom", 8, beat + melody),
    #|  part("p1", "glitch_bloom")
    #|)
  guard parse_play_source(transformed_motif, query_window=window)
    is Err(OverLimit(PatternExpansion(motif_detail))) else {
    fail("expected PatternExpansion for transformed motif")
  }
  assert_eq(motif_detail.layer, Some("melody"))

  // 4. Unnamed stacked layers report 1-based `#N`.
  let unnamed_stack =
    #|$: s("bd ~ sd ~")
    #|$: note("C4/1000000000/1000000000")
  guard parse_play_source(unnamed_stack, query_window=window)
    is Err(OverLimit(PatternExpansion(stack_detail)) as stack_problem) else {
    fail("expected PatternExpansion for unnamed stack")
  }
  assert_eq(stack_detail.section, None)
  assert_eq(stack_detail.layer, Some("#2"))
  assert_true(
    stack_problem
    .message()
    .contains("layer #2 exceeds the query expansion limit (time precision: "),
  )

  // 5. Standalone chord (internal note stack, not a user stack) leaves layer as None.
  guard parse_play_source(
      "chord(\"Cmaj7\").slow(100000000)",
      query_window=window,
    )
    is Err(OverLimit(PatternExpansion(chord_detail))) else {
    fail("expected PatternExpansion for standalone chord")
  }
  assert_eq(chord_detail.layer, None)

  // 6. Named chord layer still reports its let binding name, not `#1`.
  let named_chord =
    #|let beat = s("bd");
    #|let pad = chord("Cmaj7").slow(100000000);
    #|beat + pad
  guard parse_play_source(named_chord, query_window=window)
    is Err(OverLimit(PatternExpansion(pad_detail))) else {
    fail("expected PatternExpansion for named chord layer")
  }
  assert_eq(pad_detail.layer, Some("pad"))
}
