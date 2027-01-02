///|
/// The 2/45-cycle window these admission bounds are calibrated against.
fn calibrated_window() -> @pattern.QueryWindow {
  @pattern.QueryWindow::from_span(@time.Rational(2L, 45L)).unwrap()
}

///|
/// An event with its controls in key order: which merge set a key first
/// does not change the event.
fn admission_event_text(event : @score.EvaluatedEvent) -> String {
  let controls = [event.value.note.content()]
  event.value.controls.each((key, value) => controls.push("\{key}=\{value}"))
  controls.sort()
  "\{event.whole} \{event.part} \{controls.join(",")}"
}

///|
fn repeats(playable : ScoreInfo) -> Bool? {
  match playable.layout() {
    Loop => None
    Song(_, repeat~) => Some(repeat)
  }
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
test "bounded parser nesting, silent rhythm masking, and comment safety" {
  let window = calibrated_window()
  // Long modifier chain hits parser nesting limit before lowering.
  let long_chain = "note(\"60" + Array::make(1000, "*1").join("") + "\")"
  assert_true(
    parse_play_source(long_chain, query_window=window)
    is Err(OverLimit(Song(Nesting(limit=128)))),
  )
  // A rhythm without pulses silences the step, masking large inner multipliers.
  let masked = "note(\"60" + Array::make(8, "*1000000000").join("") + "(0,1)\")"
  assert_true(parse_play_source(masked, query_window=window) is Ok(_))
  // Deep recursive descent (with or without leading block comments) rejects nesting.
  let deep_parens = Array::make(2000, "(").join("") +
    "note(\"60\")" +
    Array::make(2000, ")").join("")
  let parser = Parser(deep_parens, catalog=@palette.Catalog::standard())
  let rejected = try parser.parse_syntax_expr() catch {
    problem => problem == OverLimit(Song(Nesting(limit=128)))
  } noraise {
    _ => false
  }
  assert_true(rejected)
  assert_true(
    parse_play_source("/* // */ " + deep_parens, query_window=window) is Err(_),
  )
  let harmless = "/* " + Array::make(140, "(\"//").join("") + " */ note(\"60\")"
  assert_true(parse_play_source(harmless, query_window=window) is Ok(_))
  // Unterminated block comments never publish a valid source prefix.
  for suffix in ["/*", "/* ", "/* x"] {
    let source = "bpm(120); note(\"64\") " + suffix
    assert_true(parse_play_source(source, query_window=window) is Err(_))
    assert_true(
      (Ok(parse_test_expr("note(\"64\") " + suffix)) catch { e => Err(e) })
      is Err(_),
    )
  }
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
        let ordinary = @score.ScoreReader(parse(source))
        let bounded = parse_play_source(
          source,
          query_window=@pattern.QueryWindow::from_span(@time.Rational(1L, 8L)).unwrap(),
        ).unwrap()
        guard bounded.body() is Pattern(expr) else { fail("expected pattern") }
        let program = @score.ScoreReader::of_expr(
          expr,
          anchors?=bounded.anchors,
        )
        for start in starts {
          for width in widths {
            let arc = @time.Span(start, start + width)
            let events = ordinary.events(during=arc)
            assert_true(
              events.length().to_double() <=
              expr.query_cost(width.to_double()).events,
            )
            assert_eq(
              program.events(during=arc).map(admission_event_text),
              events.map(admission_event_text),
            )
          }
        }
      }
    }
  }
}

///|
test "nested and flat spellings of the same events get the same event bound" {
  let groups = ["f4 ab4 c5 g5", "f4 ab4 db5 f5", "e4 g4 c5 e5", "f4 ab4 c5 f5"]
  let nested = "note(\"" +
    groups.map(group => "[\{group}]*4").join(" ") +
    "\").slow(4)"
  let flat = "note(\"" +
    groups.map(group => Array::make(4, group).join(" ")).join(" ") +
    "\").slow(4)"
  let (nested_expr, _) = parse_test_expr(nested)
  let (flat_expr, _) = parse_test_expr(flat)
  let nested_prog = @score.ScoreReader::of_expr(nested_expr)
  let flat_prog = @score.ScoreReader::of_expr(flat_expr)
  let span = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(4),
  )
  assert_eq(
    nested_prog.events(during=span).map(admission_event_text),
    flat_prog.events(during=span).map(admission_event_text),
  )
  for width in [1.0 / 90.0, 2.0 / 45.0] {
    let nested_events = nested_expr.query_cost(width).events
    let flat_events = flat_expr.query_cost(width).events
    assert_true(nested_events <= 2.0 * flat_events)
    assert_true(flat_events <= 2.0 * nested_events)
  }
}

///|
test "exponential alias DAG is rejected before lowering" {
  let dag = StringBuilder()
  dag <+ "let a0=note(\"60\");"
  for i in 1..<40 {
    dag <+ "let a\{i}=stack(a\{i - 1},a\{i - 1}.fast(2));"
  }
  dag <+ "a39"
  assert_true(
    parse_play_source(
      dag.to_string(),
      query_window=@pattern.QueryWindow::from_span(@time.Rational(1L, 90L)).unwrap(),
    )
    is Err(OverLimit(Song(Budget(_)))),
  )
}

///|
test "MergeControl admission rejects provider magnitude overflow and lowers chained gains" {
  let window = calibrated_window()
  assert_true(
    parse_play_source(
      "note(\"~ 60\").gain(\"[0.5 0.5]/1073741824/1073741824/16\")",
      query_window=window,
    )
    is Err(OverLimit(Song(Budget(_)))),
  )
  let chained = "note(\"60\")" + Array::make(25, ".gain(0.5)").join("")
  let playable = parse_play_source(chained, query_window=window).unwrap()
  guard playable.body() is Pattern(expr) else { fail("expected pattern") }
  let program = @score.ScoreReader::of_expr(expr, anchors?=playable.anchors)
  let events = program.events(
    during=@time.Span(@time.Rational::from_int(0), @time.Rational::from_int(1)),
  )
  assert_eq(events.length(), 1)
  guard events[0].value.controls.get(@control.Gain) is Some(gain) else {
    fail("expected gain control")
  }
  assert_true((gain - 1.0 / (1L << 25).to_double()).abs() < 1.0e-12)
}

///|
test "single-pattern expansion refusals report metric, measured value, and limit" {
  let window = calibrated_window()
  // Events budget.
  guard parse_play_source("s(\"bd*80000\")", query_window=window)
    is Err(OverLimit(Song(Budget(event_detail))) as event_problem) else {
    fail("expected PatternBudget for dense pattern")
  }
  assert_eq(event_detail.budget, EventsPerBlock)
  assert_eq(event_detail.limit, MAX_EVENTS_PER_QUERY.to_double())
  assert_true(event_detail.heaviest.is_empty())
  guard event_detail.usage is Measured(measured_events) else {
    fail("expected measured events")
  }
  assert_true(measured_events > MAX_EVENTS_PER_QUERY.to_double())
  let event_msg = event_problem.message()
  assert_true(
    event_msg.contains("the score is over the limit for notes at once (") &&
    event_msg.contains(" of 2048, ") &&
    event_msg.contains("%)"),
  )

  // Deep let chain hits query depth budget without exhausting the stack.
  let chain = StringBuilder()
  chain <+ "let a0=note(\"60\");"
  for i in 1..<240 {
    chain <+ "let a\{i}=a\{i - 1}.rev();"
  }
  chain <+ "a239"
  guard parse_play_source(chain.to_string(), query_window=window)
    is Err(OverLimit(Song(Budget(depth_detail))) as depth_problem) else {
    fail("expected PatternBudget for deep chain")
  }
  assert_eq(depth_detail.budget, QueryDepth)
  assert_eq(depth_detail.limit, PLAYBACK_DEPTH_LIMIT.to_double())
  assert_eq(
    depth_detail.heaviest[0].source,
    Layer(section=None, name="a239", line=Some(1)),
  )
  assert_true(
    depth_problem.message().contains("is over the limit for nesting (") &&
    depth_problem.message().contains(" of 256, "),
  )

  // Exact-time magnitude budget (huge slow factor vs modest slow factor).
  guard parse_play_source(
      "note(\"60\").every(2, slow(999999937))",
      query_window=window,
    )
    is Err(OverLimit(Song(Budget(mag_detail))) as mag_problem) else {
    fail("expected PatternBudget for magnitude overflow")
  }
  assert_eq(mag_detail.budget, TimePrecision)
  assert_eq(mag_detail.limit, playback_magnitude_limit)
  assert_true(mag_detail.heaviest.is_empty())
  assert_true(
    mag_problem.message().contains("is over the limit for time precision (") &&
    mag_problem.message().contains(" of 10000000"),
  )
  assert_true(
    parse_play_source("note(\"60\").every(2, slow(1000))", query_window=window)
    is Ok(_),
  )
}

///|
test "sequential song sections are admitted while overlapping ones reject in Draft and playback" {
  let window = @pattern.QueryWindow::from_span(@time.Rational::from_int(1)).unwrap()
  let names = ["bd", "sd", "hh", "cp", "oh"]
  let sections = names.map(name => "section(\"\{name}\",4,s(\"\{name}*512\"))")
  let parts = names.map(name => "part(\"p\{name}\",\"\{name}\")")
  let song = "song(" + sections.join(",") + "," + parts.join(",") + ")"
  assert_true(parse_play_source(song, query_window=window) is Ok(_))
  let draft = Draft(song)
  assert_true(draft.check_playback_within(window) is Ok(_))

  // Occurrences that sound together are bounded together.
  let layered = "song(" +
    sections.join(",") +
    "," +
    parts.map(part => part.replace(old=")", new=",0)")).join(",") +
    ")"
  assert_true(
    parse_play_source(layered, query_window=window)
    is Err(OverLimit(Song(Budget(_)))),
  )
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
  assert_true(diagnostic.problem is OverLimit(Song(Budget(_))))
  assert_true(draft.playback_input() is Err(_))

  // A Draft that learns its player later reports the same at the same version.
  let late = Draft(layered)
  let unchecked = late.state()
  assert_true(unchecked.diagnostic() is None)
  assert_true(late.check_playback_within(window) is Err(_))
  let checked = late.state()
  assert_eq(checked.version(), unchecked.version())
  assert_true(checked.diagnostic() is Some(_))
  assert_true(late.playback_input() is Err(_))
}

///|
test "prop: a Draft and the wire input of its text play the same, or refuse with the same problem" {
  let layers = ["bd", "sd", "hh", "cp", "oh"]
  let costly = "song(" +
    layers.map(name => "section(\"\{name}\",4,s(\"\{name}*512\"))").join(",") +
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
        let wire : Result[ScoreInfo, SourceProblem] = try {
          let source = parse_source(
            input.input,
            origins=input.sources,
            catalog=input.catalog,
          )
          ignore(source.check_limits(window))
          source.info
        } catch {
          problem => Err(problem)
        } noraise {
          playable => Ok(playable)
        }
        let draft = Draft(text) catch { _ => return false }
        match (draft.check_playback_within(window), wire) {
          (Ok({ info: a, .. }), Ok(b)) =>
            a.outline().to_owned() == b.outline().to_owned() &&
            a.bpm() == b.bpm() &&
            repeats(a) == repeats(b)
          (Err(diagnostic), Err(problem)) => diagnostic.problem == problem
          _ => false
        }
      },
    ),
    max_success=40,
  )
}

///|
test "coprime section lengths whose denominator LCM exceeds magnitude limit are rejected" {
  let window = calibrated_window()
  // 12 coprime sections exceed playback_magnitude_limit on denominator LCM.
  let twelve_primes = [3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41]
  assert_true(
    parse_play_source(coprime_song_source(twelve_primes), query_window=window)
    is Err(OverLimit(Song(Budget({ budget: TimePrecision, .. })))),
  )
  // 16 coprime sections overflow Int64 during Song construction itself.
  let sixteen_primes = [
    3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53, 59,
  ]
  assert_true(
    parse_play_source(coprime_song_source(sixteen_primes), query_window=window)
    is Err(OverLimit(Song(Budget({ budget: TimePrecision, .. })))),
  )
  // Modest coprime sections within budget are admitted.
  assert_true(
    parse_play_source(
      coprime_song_source([3, 5, 7, 11, 13]),
      query_window=window,
    )
    is Ok(_),
  )
}

///|
test "multi-section song expansion refusal names the heaviest section and bound" {
  let window = calibrated_window()
  let aurora_parts = Array::makei(14, i => "part(\"p\{i + 3}\", \"aurora\", 0)").join(
    ", ",
  )
  let source = "song(section(\"intro\", 4, s(\"bd ~ sd ~\")), section(\"drift\", 4, s(\"hh*32\")), section(\"aurora\", 4, s(\"bd*4096\")), part(\"p1\", \"intro\", 0), part(\"p2\", \"drift\", 0), \{aurora_parts})"
  guard parse_play_source(source, query_window=window)
    is Err(OverLimit(Song(Budget(detail))) as problem) else {
    fail("expected ArrangementBudget for multi-section song")
  }
  assert_eq(detail.heaviest[0].source, Section(name="aurora"))
  assert_eq(detail.window, Some(@time.Span::cycles(0, 4)))
  guard detail.usage is Measured(measured) else {
    fail("expected measured cost")
  }
  assert_true(measured > detail.limit)
  let msg = problem.message()
  assert_true(
    msg.contains("the score is over the limit for ") &&
    msg.contains(" in cycles 0..4") &&
    msg.contains("The largest shares come from:") &&
    msg.contains("    section aurora "),
  )

  // A single section or fill exceeding a block names that section.
  let heavy_section = "song(section(\"intro\", 4, s(\"bd\")), section(\"solo\", 4, s(\"bd*80000\")), part(\"p1\", \"intro\"), part(\"p2\", \"solo\"))"
  guard parse_play_source(heavy_section, query_window=window)
    is Err(OverLimit(Song(Budget(solo_detail))) as solo_problem) else {
    fail("expected PatternBudget for oversized section")
  }
  assert_eq(solo_detail.heaviest[0].source, Section(name="solo"))
  assert_eq(solo_detail.budget, EventsPerBlock)
  assert_true(
    solo_problem.message().contains("is over the limit for notes at once (") &&
    solo_problem.message().contains("\n    section solo "),
  )
  let fill_song = "song(section(\"a\", 4, s(\"bd\")), section(\"fill.heavy\", 2, s(\"bd*80000\")), part(\"p1\", \"a\", 0), part(\"p2\", \"a\", 8), fill(\"gap\", \"fill.heavy\"))"
  guard parse_play_source(fill_song, query_window=window)
    is Err(OverLimit(Song(Budget(fill_detail)))) else {
    fail("expected PatternBudget for oversized fill section")
  }
  assert_eq(fill_detail.heaviest[0].source, Section(name="fill.heavy"))
}

///|
test "a refusal shows a figure that is not a number, or too large for one" {
  let nan_problem = SourceProblem::OverLimit(
    Song(
      Budget(
        BudgetUse(
          budget=EventsPerBlock,
          usage=Measured(0.0 / 0.0),
          limit=2048.0,
        ),
      ),
    ),
  )
  assert_true(nan_problem.message().contains("NaN"))
}

///|
test "realistic multi-layer song is admitted and laps shorter than a block share it" {
  let song_12 =
    #|bpm(108);
    #|let pad = chord("Bm9 Gmaj7 Dmaj9 A6").slow(8).s("pad").attack(2.5).release(4).gain(0.22).lpf(sine.range(500, 2200).slow(8), 1.2).room(0.7);
    #|let sub_chords = note("B1@3 B1@3 B1@2 G1@3 G1@3 G1@2 D2@3 D2@3 D2@2 A1@3 A1@3 A1@2").slow(4).s("bass").gain(0.5).lpf(380);
    #|let mb = note("B4 F#5 D5 [A4 C#5] F#5 E5 B4 D5").s("mbira_b4").gain(0.4).pan(sine.range(-0.6, 0.6).slow(4)).room(0.35);
    #|let mb2 = note("F#5 ~ A5 E5 ~ C#6").s("mbira_fs5").slow(2).gain(0.28).pan(-0.4).room(0.5);
    #|let swell = s("~ kalimba_g5 ~ ~").slow(2).speed(-1).gain(0.3).room(0.6);
    #|let grain = note("F#4*8").s("piano_c4").begin("0 0.05 0.1 0.02 0.08 0.01 0.06 0.03").end(0.14).gain("0.25 0.1 0.18 0.08").pan("-0.7 0.7").degradeBy(0.4).room(0.3);
    #|let keys = note("F#5@3 E5 D5@2 ~@2 A5@3 F#5 B4@4").slow(4).s("piano_c4").gain(0.3).room(0.6);
    #|let ping = s("~ ping ~ ~ ~ ~ ping ~").slow(2).gain(0.12).pan(sine.range(-0.8, 0.8).slow(4)).room(0.8);
    #|let beat = stack(s("bd ~ ~ bd ~ bd ~ ~").gain(0.4), s("hh*8").gain("0.1 0.04 0.07 0.03"), s("~ ~ cp ~ ~ ~ cp ~").gain(0.1).room(0.5), s("burst(3,8,2)").gain(0.07).pan(sine.range(-1, 1).fast(2)));
    #|let stab = chord("~ Bm9@3 ~@4 ~ Gmaj7@3 ~@4 ~ Dmaj9@3 ~@4 ~ A6@3 ~@4").slow(8).s("pluck").gain(0.2).lpf(1400, 3).pan(0.3).room(0.75);
    #|let hats16 = s("[hh*16]?").gain("0.1 0.04 0.07 0.03").gate(0.5);
    #|song(
    #|  section("ice", 4, stack(pad, swell, ping)),
    #|  section("aurora", 8, stack(pad, mb, mb2, keys, sub_chords, beat, grain, stab, hats16)),
    #|  section("north", 4, stack(pad, mb.slow(2), keys, swell).fadeOut(4)),
    #|  part("p1", "ice"),
    #|  part("p2", "aurora"),
    #|  part("p3", "north")
    #|)
  let browser_window = @pattern.QueryWindow::from_span(@time.Rational(1L, 90L)).unwrap()
  for window in [browser_window, calibrated_window()] {
    assert_true(parse_play_source(song_12, query_window=window) is Ok(_))
    assert_true(
      parse_play_source(song_12 + ".repeat()", query_window=window) is Ok(_),
    )
  }
  // Laps shorter than one block divide it, so only their density counts.
  let short_once = "song(section(\"tiny\", 1/100, s(\"bd*1024\")), part(\"p1\", \"tiny\"))"
  assert_true(
    parse_play_source(short_once, query_window=calibrated_window()) is Ok(_),
  )
  assert_true(
    parse_play_source(
      short_once + ".repeat()",
      query_window=calibrated_window(),
    )
    is Ok(_),
  )
  assert_true(
    parse_play_source(
      short_once.replace(old="1024", new="65536") + ".repeat()",
      query_window=calibrated_window(),
    )
    is Err(OverLimit(Song(Budget(_)))),
  )
}

///|
test "arrangement admission reports overflow and rejects rational arithmetic overflow" {
  let long_window = @pattern.QueryWindow::from_span(
    @time.Rational::from_int(200),
  ).unwrap()
  guard parse_play_source(
      "song(section(\"a\", 1/9000000, s(\"bd\")), part(\"p\", \"a\")).repeat()",
      query_window=long_window,
    )
    is Err(OverLimit(Song(Budget(detail)))) else {
    fail("expected a playback budget refusal")
  }
  assert_eq(detail.usage, Overflow)
  assert_eq(detail.heaviest[0].usage, Overflow)
  assert_true(detail.to_string().contains("(overflow, limit "))

  // Rational arithmetic overflow in exact_arrangement_peak is rejected directly
  // as a Magnitude limit error (no approximate fallback).
  let overflow_window = @pattern.QueryWindow::from_span(
    @time.Rational(1L, 4611686018427387902L),
  ).unwrap()
  let fractional_song = "song(section(\"a\", 1/3, s(\"bd\")), section(\"b\", 1/3, s(\"sd\")), part(\"p1\", \"a\"), part(\"p2\", \"b\"))"
  assert_true(
    parse_play_source(fractional_song, query_window=overflow_window)
    is Err(OverLimit(Song(Budget({ budget: TimePrecision, .. })))),
  )
}

///|
test "arbitrary decimal .gate(...) never inflates time precision" {
  let window = calibrated_window()
  let base_mag = parse_test_expr("note(\"C4@4 D4@4 E4@4 F4@4\").slow(8)").0.query_cost(
      window.span.to_double(),
    ).magnitude
  for ratio in ["0.88", "0.65", "0.123456"] {
    let gated_mag = parse_test_expr(
        "note(\"C4@4 D4@4 E4@4 F4@4\").slow(8).gate(\{ratio})",
      ).0.query_cost(window.span.to_double()).magnitude
    assert_eq(gated_mag, base_mag)
  }
}

///|
test "time-precision and expansion refusals identify the offending layer" {
  let window = calibrated_window()

  // 1. Named let layer inside a stacked section.
  let stacked_section =
    #|let beat = s("bd ~ sd ~");
    #|let melody = note("C4@4 D4@4 E4@4 F4@4").slow(8).fast(1.37).fast(100000);
    #|song(section("glitch_bloom", 8, beat + melody), part("p1", "glitch_bloom"))
  guard parse_play_source(stacked_section, query_window=window)
    is Err(OverLimit(Song(Budget(detail))) as problem) else {
    fail("expected PatternBudget for over-precision melody layer")
  }
  assert_eq(detail.budget, TimePrecision)
  assert_eq(
    detail.heaviest[0].source,
    Layer(section=Some("glitch_bloom"), name="melody", line=Some(2)),
  )
  assert_true(
    problem
    .message()
    .contains(
      "melody in glitch_bloom (line 2) is over the limit for time precision (",
    ),
  )

  // 2. Mix wrapper delegates to inner offending layer.
  let wrapped_mix =
    #|let beat = s("bd ~ sd ~");
    #|let melody = note("C4/1000000000/1000000000");
    #|let mix = (beat + melody).gain(0.8);
    #|song(section("glitch_bloom", 8, mix), part("p1", "glitch_bloom"))
  guard parse_play_source(wrapped_mix, query_window=window)
    is Err(OverLimit(Song(Budget(mix_detail)))) else {
    fail("expected PatternBudget for wrapped mix")
  }
  assert_eq(
    mix_detail.heaviest[0].source,
    Layer(section=Some("glitch_bloom"), name="melody", line=Some(2)),
  )

  // 3. Transform on an innocent motif blames the outer layer (`melody`).
  let transformed_motif =
    #|let beat = s("bd ~ sd ~");
    #|let motif = note("C4 D4");
    #|let melody = motif.slow(8).fast(10000000);
    #|song(section("glitch_bloom", 8, beat + melody), part("p1", "glitch_bloom"))
  guard parse_play_source(transformed_motif, query_window=window)
    is Err(OverLimit(Song(Budget(motif_detail)))) else {
    fail("expected PatternBudget for transformed motif")
  }
  assert_eq(
    motif_detail.heaviest[0].source,
    Layer(section=Some("glitch_bloom"), name="melody", line=Some(3)),
  )

  // 4. Unnamed stacked layers report 1-based `#N`.
  let unnamed_stack =
    #|$: s("bd ~ sd ~")
    #|$: note("C4/1000000000/1000000000")
  guard parse_play_source(unnamed_stack, query_window=window)
    is Err(OverLimit(Song(Budget(stack_detail))) as stack_problem) else {
    fail("expected PatternBudget for unnamed stack")
  }
  assert_eq(
    "\{stack_detail.heaviest[0].source}",
    "note(\"C4/1000000000/1000000… (line 2)",
  )
  assert_true(
    stack_problem
    .message()
    .contains("(line 2) is over the limit for time precision ("),
  )

  // 5. Standalone chord leaves heaviest empty; named chord reports its binding name.
  guard parse_play_source(
      "chord(\"Cmaj7\").slow(100000000)",
      query_window=window,
    )
    is Err(OverLimit(Song(Budget(chord_detail)))) else {
    fail("expected PatternBudget for standalone chord")
  }
  assert_true(chord_detail.heaviest.is_empty())
  let named_chord =
    #|let beat = s("bd");
    #|let pad = chord("Cmaj7").slow(100000000);
    #|beat + pad
  guard parse_play_source(named_chord, query_window=window)
    is Err(OverLimit(Song(Budget(pad_detail)))) else {
    fail("expected PatternBudget for named chord layer")
  }
  assert_eq(
    pad_detail.heaviest[0].source,
    Layer(section=None, name="pad", line=Some(2)),
  )
}

///|
test "a late start does not spend the material's time precision budget" {
  let source =
    #|bpm(120.001);
    #|song(section("s", 1, note("60").fast(0.9999997)), part("late", "s", 20497/2))
  let draft = Draft(source)
  let input = draft.playback_input().unwrap()
  let score = finish_score(input, hz=48000)
  assert_true(draft.check_playback_within(score.window) is Ok(_))
  let clock = @transport.Clock::at_start(
    @meter.Tempo(120.001),
    @meter.SampleRate(48000.0),
  )
  let run = @fixture.performance(clock.grid(), @meter.BlockFrames(128))
  @fixture.restart(run, score.program)
  let start = @time.Rational(20497L, 2L)
  let expected = clock.sample_at(@meter.reachable(start).unwrap())
  assert_true(
    clock.advance(((expected - 1L) / 128L * 128L).to_uint()) is Completed,
  )
  assert_true(@read.begin_block(run, clock.tick(), clock.tempo()) is Completed)
  assert_true(@read.next_member(run))
  let rows = @read.notes(run)
  assert_true(@read.is_onset(rows, 0))
  let span = @read.span()
  assert_true(@read.project_span(rows, 0, span) is Completed)
  assert_eq(@read.start_tick(span), 20497L * score.ticks / 2L)
}

///|
test "independent occurrence grids need no global denominator" {
  let source =
    #|song(section("a", 1, s("bd")), part("a1", "a", 1/4001), part("a2", "a", 1/4003))
  let draft = Draft(source)
  let score = finish_score(draft.playback_input().unwrap(), hz=48000)
  assert_true(draft.check_playback_within(score.window) is Ok(_))
}

///|
test "ScoreAudit::seal catches single-score BlockReads with onset plus follower reads" {
  let source =
    #|let pad_layer = note("C4 E4 G4").s("pad").lpf(sine.range(400, 2400).slow(4));
    #|let bass_layer = note("C2 G2").s("bass").gain(sine.range(0.4, 0.9));
    #|song(
    #|  section("dense_intro", 16, pad_layer + bass_layer),
    #|  section("quiet_outro", 16, note("C4")),
    #|  part("a", "dense_intro", 0),
    #|  part("b", "quiet_outro", 16)
    #|)
  let input = PlaybackInput::text(source)
  // Large polyphony drives follower_reads past READ_LIMIT while onset reads stay small.
  let outcome = Ok(
    compile_score(
      input,
      calibrated_window(),
      48000,
      uniform_pools(max_voices=40000),
    ),
  ) catch {
    e => Err(e)
  }
  guard outcome is Err(OverLimit(Song(Budget(detail))) as problem) else {
    fail("expected BudgetUse(BlockReads) from ScoreAudit::seal")
  }
  assert_eq(detail.budget, BlockReads)
  assert_eq(detail.limit, @build.READ_LIMIT.to_double())
  guard detail.usage is Measured(used) else {
    fail("expected numeric read usage")
  }
  assert_true(used > @build.READ_LIMIT.to_double())
  assert_eq(detail.window, Some(@time.Span::cycles(0, 16)))
  assert_true(!detail.heaviest.is_empty())
  let msg = problem.message()
  assert_true(
    msg.contains("is over the limit for control reads (") &&
    msg.contains(" of 65536") &&
    msg.contains("in cycles 0..16"),
  )
}

///|
test "parse and parse_song attribute lowerability failures via PatternExpr::query_cost" {
  // 1. Standalone chord uses attributable=false, so heaviest stays empty.
  let chord_result : Result[@score.Pattern, SourceProblem] = Ok(
    parse("chord(\"Cmaj7\").slow(100000000)"),
  ) catch {
    problem => Err(problem)
  }
  guard chord_result is Err(OverLimit(Song(Budget(chord_detail)))) else {
    fail("expected PlaybackBudget for standalone chord via parse")
  }
  assert_true(chord_detail.heaviest.is_empty())

  // 2. Named chord binding carries its label through PatternExpr::query_cost.
  let named_chord =
    #|let beat = s("bd");
    #|let pad = chord("Cmaj7").slow(100000000);
    #|beat + pad
  let pad_result : Result[@score.Pattern, SourceProblem] = Ok(
    parse(named_chord),
  ) catch {
    problem => Err(problem)
  }
  guard pad_result is Err(OverLimit(Song(Budget(pad_detail)))) else {
    fail("expected PlaybackBudget for named chord via parse")
  }
  assert_eq(
    pad_detail.heaviest[0].source,
    Layer(section=None, name="pad", line=Some(2)),
  )

  // 3. A branch without a name is known by its code.
  let stack_result : Result[@score.Pattern, SourceProblem] = Ok(
    parse("s(\"bd\") + s(\"sd\").slow(100000000)"),
  ) catch {
    problem => Err(problem)
  }
  guard stack_result is Err(OverLimit(Song(Budget(stack_detail)))) else {
    fail("expected PlaybackBudget for anonymous stack via parse")
  }
  assert_eq(
    "\{stack_detail.heaviest[0].source}",
    "s(\"sd\").slow(100000000) (line 1)",
  )

  // 4. parse_song preserves named binding attribution via PatternExpr::query_cost.
  let song_source =
    #|let beat = s("bd");
    #|let pad = chord("Cmaj7").slow(100000000);
    #|song(section("a", 1, beat + pad), part("p1", "a"))
  let song_result : Result[@timeline.Timeline[@score.Pattern], SourceProblem] = Ok(
    parse_song(song_source),
  ) catch {
    problem => Err(problem)
  }
  guard song_result is Err(OverLimit(Song(Budget(song_detail)))) else {
    fail("expected PlaybackBudget for named chord via parse_song")
  }
  assert_eq(
    song_detail.heaviest[0].source,
    Layer(section=None, name="pad", line=Some(2)),
  )
}

///|
test "parse and parse_song reject deep chained expressions with QueryDepth instead of overflowing stack" {
  let chain = StringBuilder()
  chain <+ "let a0=note(\"60\");"
  for i in 1..<=16 {
    chain <+ "let a\{i}=a\{i - 1}"
    for _ in 0..<28 {
      chain <+ ".rev()"
    }
    chain <+ ";"
  }
  let prefix = chain.to_string()
  let parse_result : Result[@score.Pattern, SourceProblem] = Ok(
    parse("\{prefix}a16"),
  ) catch {
    problem => Err(problem)
  }
  guard parse_result is Err(OverLimit(Song(Budget(parse_detail)))) else {
    fail("expected PlaybackBudget for deep chained parse")
  }
  assert_eq(parse_detail.budget, QueryDepth)
  assert_eq(
    parse_detail.heaviest[0].source,
    Layer(section=None, name="a16", line=Some(1)),
  )

  let song_result : Result[@timeline.Timeline[@score.Pattern], SourceProblem] = Ok(
    parse_song("\{prefix}song(section(\"s\",1,a16),part(\"p\",\"s\"))"),
  ) catch {
    problem => Err(problem)
  }
  guard song_result is Err(OverLimit(Song(Budget(song_detail)))) else {
    fail("expected PlaybackBudget for deep chained parse_song")
  }
  assert_eq(song_detail.budget, QueryDepth)
  assert_eq(
    song_detail.heaviest[0].source,
    Layer(section=None, name="a16", line=Some(1)),
  )
}

///|
test "a budget error finds its layer below hundreds of nested stacks" {
  let text = StringBuilder()
  text <+ "let a0=note(\"60\");"
  for i in 1..<=16 {
    text <+ "let a\{i}=\{"stack(".repeat(28)}a\{i - 1}\{",a0)".repeat(28)};"
  }
  text <+ "a16"
  let message = try {
    ignore(parse(text.to_string()))
    ""
  } catch {
    problem => "\{problem}"
  }
  assert_eq(
    message, "position 127: a0 (line 1) is over the limit for pattern work (417596 of 65536, 637%)",
  )
}

///|
test "a budget error comes at once when every method doubles the work" {
  for tail in [".jux(rev())", ".every(2, rev())"] {
    let doubled = "s(\"bd\")" + tail.repeat(100)
    for
      text in [
        "\{doubled}.fast(2)",
        "let a = stack(\{doubled}.fast(2), s(\"hh\")); a.fast(2)",
      ] {
      let refused = try {
        ignore(parse(text))
        false
      } catch {
        OverLimit(Song(Budget(_))) => true
        _ => false
      }
      assert_true(refused, msg=text)
    }
  }
}

///|
test "a budget error names a host's own instrument" {
  let catalog = @palette.Catalog::standard().add_instrument("tick")
  let source = "note(\"C4 E4 G4\").s(\"tick\").lpf(sine.range(400, 2400).slow(4))"
  let pools = ReadOnlyArray::makei(pool_count + 1, _ => {
    @compiled.PoolProfile(
      keys=ReadOnlyArray::from_array(score_controls[:]),
      max_voices=72000,
      has_body=false,
    )
  })
  let input = PlaybackInput::text(source, catalog~)
  let message = try {
    ignore(compile_score(input, calibrated_window(), 48000, pools))
    "accepted"
  } catch {
    problem => problem.message()
  }
  assert_true(message.contains("signals on held tick notes"), msg=message)
}

///|
test "loopCycle admission separates denominator scaling and nested loop resets from genuine overflow" {
  let window = calibrated_window()
  for
    admitted in [
      "s(\"bd*16\").slow(1024).loopCycle(1023)", "s(\"bd*16\").slow(1024).loopCycle(0, 1024)",
      "s(\"bd*16\").slow(256).loopCycle(0, 256).loopCycle(0, 16)", "s(\"bd sd\").loopCycle(0, 256).loopCycle(0, 256).loopCycle(0, 256)",
      "s(\"bd sd\").loopCycle(0, 1024).loopCycle(0, 1024).loopCycle(0, 1024)", "s(\"bd sd\").loopCycle(4096).loopCycle(4096)",
    ] {
    assert_true(Draft(admitted).check_playback_within(window) is Ok(_))
  }
  for
    rejected in [
      "note(\"C4\").loopCycle(2147483647)", "note(\"C4\").loopCycle(4096).slow(4096)",
    ] {
    guard Draft(rejected).check_playback_within(window) is Err(diagnostic) &&
      diagnostic.problem is OverLimit(Song(Budget(detail))) else {
      fail("expected TimePrecision refusal for " + rejected)
    }
    assert_eq(detail.budget, TimePrecision)
  }
}

///|
test "refusing 24 distinct every(2, fast(p)) factors with a non-zero window stays fast" {
  let primes : ReadOnlyArray[Int32] = [
    2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53, 59, 61, 67, 71, 73,
    79, 83, 89,
  ]
  let buf = StringBuilder()
  buf.write_string("let x = s(\"bd\"); x")
  for p in primes {
    buf.write_string(".every(2, fast(\{p}))")
  }
  let window = @pattern.QueryWindow::from_span(@time.Rational(2L, 45L)).unwrap()
  guard Draft(buf.to_string()).check_playback_within(window) is Err(diagnostic) &&
    diagnostic.problem is OverLimit(Song(Budget(_))) else {
    fail("expected Budget refusal for 24 distinct every(2, fast(p)) factors")
  }
}

///|
/// Each of the 8 layers that count as one costs 448 block reads: 2 notes × 14 controls × 16. A control is one, its signal
/// another, and it is read on its clock, through all 14 that move it.
fn pad_stack(layers : Int32) -> String {
  let layers = Array::make(8 * layers, "note(\"C4\").s(\"pad\")").join(" + ")
  "(\{layers})" + ".attack(sine)".repeat(14) + ".late(1)".repeat(14)
}

///|
/// Two pad sections of the given layer counts, separated by a silent one.
fn two_pad_sections(first : Int32, second : Int32) -> String {
  "song(section(\"first\", 4, \{pad_stack(first)}), section(\"rest\", 4, silence()), section(\"second\", 4, \{pad_stack(second)}), part(\"p1\", \"first\"), part(\"p2\", \"rest\"), part(\"p3\", \"second\"))"
}

///|
fn block_read_refusal(text : String) -> @song.BudgetUse raise {
  try finish_score(PlaybackInput::text(text)) catch {
    SourceProblem::OverLimit(Song(Budget({ budget: BlockReads, .. } as over))) =>
      over
    error => raise error
  } noraise {
    score => fail("not refused: \{score.cost.reads}")
  }
}

///|
test "the heavier of two sections far over the read budget is blamed" {
  let control_first = block_read_refusal(two_pad_sections(28, 24))
  let control_second = block_read_refusal(two_pad_sections(24, 28))
  for
    row in [
      (28, 24, "first", "100352", "153%"),
      (24, 28, "second", "100352", "153%"),
      (32, 39, "second", "139776", "213%"),
      (39, 32, "first", "139776", "213%"),
    ] {
    let (first, second, heavier, used, percent) = row
    let over = block_read_refusal(two_pad_sections(first, second))
    let label = "\{first}/\{second}: \{over}"
    let window = if heavier == "first" {
      control_first.window
    } else {
      control_second.window
    }
    assert_eq(over.window, window, msg=label)
    assert_eq(over.heaviest.length(), 5, msg=label)
    let places : Set[(Int32, Int32)] = Set([])
    for share in over.heaviest {
      guard share.source is Branch(section=Some(section), line~, column~, ..) else {
        fail(label)
      }
      assert_eq(section, heavier, msg=label)
      places.insert((line, column))
    }
    assert_eq(places.length(), 5, msg=label)
    assert_true(label.contains("(\{used} of 65536, \{percent})"), msg=label)
  }
}

///|
test "the total of block reads follows every layer of a dense stack" {
  for layers in [24, 28, 32, 36, 39] {
    let over = block_read_refusal(pad_stack(layers))
    assert_eq(over.usage, Measured(3584.0 * layers.to_double()))
  }
}

///|
test "a pattern that doubles again and again is refused by its text" {
  let problem_of = leaf => {
    let lets = Array::makei(18, i => "let a\{i + 1} = a\{i} + a\{i};")
    let text = "let a0 = \{leaf};\n\{lets.join("\n")}\na18"
    match Draft(text).check_playback_within(calibrated_window()) {
      Err({ problem, .. }) => problem
      Ok(_) => fail("expected it to be too much: \{leaf}")
    }
  }
  guard problem_of("note(\"60\")") is OverLimit(Song(Budget(detail))) else {
    fail("expected too many notes at once")
  }
  assert_eq(detail.budget, EventsPerBlock)
  assert_true(
    problem_of("silence()") is OverLimit(Song(Exhausted(Construction, ..))),
  )
}
