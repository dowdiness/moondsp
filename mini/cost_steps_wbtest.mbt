///|
/// The most of a score that a block of 128 frames at 48 kHz can play.
fn block_window() -> @pattern.QueryWindow {
  @pattern.QueryWindow::from_span(@time.Rational(1L, 90L)).unwrap()
}

///|
/// What the draft check says of a score that is over a limit.
fn over_limit(
  text : String,
  catalog~ : @palette.Catalog = with_effects,
) -> @song.BudgetUse raise {
  match Draft(text, catalog~).check_playback_within(block_window()) {
    Err({ problem: OverLimit(Song(Budget(over))), .. }) => over
    _ => fail("expected a refusal: \{text}")
  }
}

///|
/// Its spending of `budget`, explained, for a score that plays.
fn explained(
  text : String,
  budget : @song.PlaybackBudget,
) -> @song.BudgetUse raise {
  Draft(text).check_playback_within(block_window()).unwrap().spendings
  .iter()
  .find_first(spending => spending.budget == budget)
  .unwrap()
  .explain()
}

///|
/// The steps without what the lines are padded with.
fn rows(use_ : @song.BudgetUse) -> Array[String] {
  use_.steps
  .iter()
  .map(step => {
    let place = match step.position {
      Some({ line, column, .. }) => "\{line}:\{column}"
      None => "-"
    }
    let count = match step.usage {
      Measured(used) => @song.format_bound_number(used)
      Overflow => "overflow"
    }
    "\{place} \{step.code} \{count}"
  })
  .collect()
}

///|
/// A block is 1/90 of a cycle at most. Its ends cut into two notes, whatever
/// splits them: 64/90 + 2, 64*12/90 + 2, 4 times that share, 64 times that.
test "each call counts what the score would spend if it ended there" {
  let over = over_limit(
    "let g = s(\"hh*64\").ply(12).fast(4).fast(64); $: g\n$: s(\"bd*4\")",
  )
  debug_inspect(
    rows(over),
    content=(
      #|[
      #|  "1:9 s(\"hh*64\") 3",
      #|  "1:19 .ply(12) 11",
      #|  "1:27 .fast(4) 37",
      #|  "1:35 .fast(64) 2187",
      #|  "1:49 2 patterns together 2189",
      #|]
    ),
  )
  assert_eq(over.figures(), "2189 of 2048")
  assert_eq(OverLimit(Song(Budget(over))).at(), Some(34))
}

///|
test "calls are placed after parentheses and comments" {
  let text = "(note(\"c4 e4\")  // a . comment\n .s(\"pad\") ).ply(9) /* . */ .fast(128)  // .\n.ply(9)"
  // 2/90 + 2, the same with 9 times the share, then 128 times and 9 times that.
  debug_inspect(
    rows(explained(text, EventsPerBlock)),
    content=(
      #|["1:2 note(\"c4 e4\") 3", "2:29 .fast(128) 28", "3:1 .ply(9) 233"]
    ),
  )
}

///|
test "a call that sets several things is one step" {
  let draft = Draft("s(\"bd\").lpf(800, 1).hpf(100, 1)")
  let { info, .. } = draft.check_playback_within(block_window()).unwrap()
  let steps = info.sources
    .step_root(None)
    .unwrap()
    .steps(QueryWork, 1.0, @score.QueryCosts())
  assert_eq(steps.map(step => step.code), [
    "s(\"bd\")", ".lpf(800, 1)", ".hpf(100, 1)",
  ])
}

///|
test "a call that adds a changed copy is one step" {
  let calls = [
    ".off(1/8, transpose(7))", ".superimpose(fast(2))", ".jux(rev())",
  ]
  for call in calls {
    let use_ = explained("s(\"bd hh\")\{call}", EventsPerBlock)
    assert_eq(use_.steps.length(), 2)
    assert_eq(use_.steps[1].code, call)
    assert_eq(use_.steps[1].usage, use_.usage)
  }
}

///|
test "a stack goes on with its heaviest pattern" {
  let heavy = "s(\"hh*128\").ply(360)"
  let texts = [
    "stack(s(\"bd\"), \{heavy}, \{heavy}, s(\"sd\"), \{heavy}, \{heavy}, \{heavy})",
    "$: s(\"bd\")\n$: \{heavy}\n$: \{heavy}\n$: \{heavy}\n$: \{heavy}\n$: \{heavy}\n$: s(\"sd\")",
    "s(\"bd\") + \{heavy} + \{heavy} + \{heavy} + \{heavy} + \{heavy} + s(\"sd\")",
  ]
  for text in texts {
    let over = over_limit(text)
    let steps = over.steps
    assert_eq(steps.length(), 3)
    assert_eq(steps[1].code, ".ply(360)")
    assert_eq(steps[2].code, "7 patterns together")
    assert_eq(steps[2].usage, over.usage)
  }
}

///|
test "parts that sound together are the last step, in no one place" {
  let parts = Array::makei(96, i => "part(\"p\{i}\",\"a\",0)").join(",")
  let over = over_limit("song(section(\"a\",4,s(\"bd*2048\")),\{parts})")
  debug_inspect(
    rows(over),
    content=(
      #|["1:20 s(\"bd*2048\") 25", "- 96 parts played in one block 2377"]
    ),
  )
  assert_true(OverLimit(Song(Budget(over))).at() is None)
}

///|
test "the section that spends the most is followed" {
  let use_ = explained(
    "let roll = s(\"hh*128\").ply(45);\nsong(section(\"a\",4,s(\"bd*8\")),section(\"b\",4,roll),part(\"x\",\"a\",0),part(\"y\",\"b\",0))",
    EventsPerBlock,
  )
  assert_eq(use_.steps[1].code, ".ply(45)")
  assert_eq(use_.steps[1].position.map(p => p.line), Some(1))
}

///|
test "the call that spoils the precision is named" {
  let over = over_limit("s(\"bd*7\").fast(1.0123)\n.slow(1.0777).late(1/997)")
  assert_true(over.budget is TimePrecision)
  assert_eq(over.steps[0].code, "s(\"bd*7\")")
  assert_eq(over.steps[over.steps.length() - 1].usage, over.usage)
}

///|
test "nesting has no steps" {
  assert_true(
    explained("s(\"bd\").fast(2).rev().fast(3)", QueryDepth).steps.is_empty(),
  )
}

///|
test "a call that lowers the count is a step too" {
  // 128/90 + 2, 5 times the share, a third of that.
  debug_inspect(
    rows(explained("s(\"hh*128\").fast(5).slow(3)", EventsPerBlock)),
    content=(
      #|["1:1 s(\"hh*128\") 4", "1:12 .fast(5) 10", "1:20 .slow(3) 5"]
    ),
  )
}

///|
test "prop: the way ends at the whole, and each step before it tells something" {
  let call = @cqc.elements([
    ".ply(3)", ".fast(5)", ".slow(3)", ".rev()", ".off(1/8, transpose(7))", ".superimpose(fast(2))",
    ".jux(rev())", ".every(3, ply(4))", ".transpose(12)", ".gain(sine)", ".degradeBy(0.3)",
    ".room(0.2)", ".s(\"pad\")",
  ])
  let gen = call
    .array_with_size(5)
    .zip(@cqc.elements(["pattern", "stack", "song"]))
    .zip(@cqc.elements([@song.PlaybackBudget::EventsPerBlock, TimePrecision]))
  @qc.quick_check(
    @qc.forall(gen, t => {
      let ((calls, around), budget) = t
      let layer = "note(\"C4 [E4 G4]*3\")\{calls.join("")}"
      let text = match around {
        "pattern" => layer
        "stack" => "stack(s(\"bd\"), \{layer}).fast(2)"
        _ =>
          "song(section(\"a\", 2, stack(s(\"bd\"), \{layer})), part(\"p\", \"a\", 0), part(\"q\", \"a\", 1))"
      }
      let draft = Draft(text) catch { _ => return false }
      let use_ = match draft.check_playback_within(block_window()) {
        Ok({ spendings, .. }) =>
          nearest_limits(spendings)
          .iter()
          .find_first(spending => spending.budget == budget)
          .unwrap()
          .explain()
        Err({ problem: OverLimit(Song(Budget(over))), .. }) => over
        Err({ problem: OverLimit(_), .. }) => return true
        Err(_) => return false
      }
      let usages = use_.steps.map(step => step.usage)
      if usages.is_empty() {
        // Where the parts stand in the song can need the finest time.
        return budget is TimePrecision &&
          around == "song" &&
          use_.heaviest is [{ source: Section(_), .. }]
      }
      // The last can be there only to end at the whole.
      let tells = for i in 1..<(usages.length() - 1) {
        let factor = use_.steps[i].factor(use_.steps[i - 1])
        if factor < @song.STEP_FACTOR && factor > 1.0 / @song.STEP_FACTOR {
          break false
        }
      } nobreak {
        true
      }
      tells &&
      usages.length() <= @song.MAX_COST_STEPS &&
      usages[usages.length() - 1].shown() == use_.usage.shown()
    }),
    max_success=150,
  )
}

///|
/// The compiled score counts whole notes for each layer, so it can be nearer the
/// limit than the text is. It explains itself as well.
test "the compiled count of notes has the steps of the text" {
  let texts = [
    "stack(s(\"hh*128\").ply(20), s(\"bd\"))", "song(section(\"a\", 4, s(\"hh*128\").ply(20)), part(\"p\", \"a\"))",
  ]
  for text in texts {
    let draft = Draft(text)
    ignore(draft.check_playback_within(block_window()).unwrap())
    let request = @compiled.Request(window=block_window(), hz=48000, pools=[])
    let (_, _, compiled) = draft
      .playback_input()
      .unwrap()
      .to_song()
      .compile(request)
    let use_ = compiled
      .iter()
      .find_first(spending => spending.budget == EventsPerBlock)
      .unwrap()
      .explain()
    assert_eq(rows(use_), rows(explained(text, EventsPerBlock)))
    assert_eq(use_.steps[1].code, ".ply(20)")
  }
}

///|
/// Where a refusal of `text` starts, as the code from there on.
fn refused_at(text : String) -> String raise {
  guard! OverLimit(Song(Budget(over_limit(text)))).at() is Some(at)
  text[at:].to_owned()
}

///|
test "a refusal starts at the largest multiplier, or at a literal over the limit" {
  assert_eq(
    refused_at("s(\"hh*64\").ply(256).fast(8).fast(2)"),
    ".ply(256).fast(8).fast(2)",
  )
  // 1454 more, then 1456 more.
  assert_eq(refused_at("s(\"hh*256\").ply(512).fast(2)"), ".ply(512).fast(2)")
  assert_eq(
    refused_at("s(\"hh*240000\").ply(3).fast(2)"),
    "s(\"hh*240000\").ply(3).fast(2)",
  )
  // The other pattern adds too little to be the cause.
  assert_eq(
    refused_at("stack(s(\"hh*184300\"), s(\"bd\"))"),
    "s(\"hh*184300\"), s(\"bd\"))",
  )
}

///|
test "a chord progression goes on through its voicing methods" {
  debug_inspect(
    rows(over_limit("(chord(\"Am7*64 Dm7*64\").range(\"C3 C5\")).ply(512)")),
    content=(
      #|["1:2 chord(\"Am7*64 Dm7*64\").rang… 14", "1:40 .ply(512) 2967"]
    ),
  )
  assert_eq(
    refused_at(
      "let c = chord(\"Am7*4 Dm7*4\").range(\"C3 C5\"); c.voiceLead().ply(3).fast(8000)",
    ),
    ".fast(8000)",
  )
}

///|
test "a count too large to measure is a step, and ends the way" {
  let usages : Array[@song.BudgetUsage] = [
    Measured(2.0),
    Measured(3.0e300),
    Overflow,
    Overflow,
  ]
  let steps = usages.mapi((i, usage) => @song.CostStep::{
    position: None,
    code: "\{i}",
    usage,
  })
  // The last one adds nothing that can be told.
  assert_eq(@song.telling_steps(steps, Overflow).map(step => step.code), [
    "0", "1", "2",
  ])
}

///|
test "how often a section plays decides which is followed" {
  let often = Array::makei(20, i => "part(\"p\{i}\",\"often\",0)").join(",")
  let use_ = explained(
    "song(section(\"heavy\",4,s(\"hh*128\").ply(5)),section(\"often\",4,s(\"bd*128\").ply(2)),part(\"h\",\"heavy\",0),\{often})",
    EventsPerBlock,
  )
  assert_eq(use_.steps[0].code, "s(\"bd*128\")")
  assert_eq(
    use_.steps[use_.steps.length() - 1].code,
    "21 parts played in one block",
  )
}

///|
test "of equal patterns the first is followed" {
  let line = "s(\"hh*128\").ply(480)"
  assert_eq(
    over_limit("stack(\{line},\{line},\{line},\{line})").steps[1].position.map(p => {
      p.column
    }),
    Some("stack(\{line}".length() - ".ply(480)".length() + 1),
  )
}

///|
test "a long way is shown by its larger changes" {
  let steps = Array::makei(60, i => @song.CostStep::{
    position: None,
    code: "\{i}",
    usage: Measured((1L << i).to_double()),
  })
  let told = @song.telling_steps(steps, steps[59].usage)
  assert_true(told.length() > 4 && told.length() <= @song.MAX_COST_STEPS)
  assert_eq(told[0].code, "0")
  assert_eq(told[told.length() - 1].code, "59")
}

///|
test "what stands before an effect is blamed by its own name" {
  // The other pattern alone would be named if the first had none.
  let text = "$: s(\"hh*128\").ply(60).echo(0.3).fast(32)\n$: s(\"hh*4\")"
  let over = over_limit(text)
  assert_eq(
    "\{over.heaviest[0].source}",
    "s(\"hh*128\").ply(60).echo(0.… (line 1)",
  )
}

///|
test "a page gets the place of every problem that has one" {
  assert_eq(
    OverLimit(Song(Exhausted(Construction, at=17, limit=1000))).wire_json(),
    {
      "kind": "over-limit",
      "at": 17,
      "message": "the score is over the limit for notation (more than 1000)",
    },
  )
  let text = "s(\"hh*64\").ply(256).fast(8).fast(2)"
  guard! OverLimit(Song(Budget(over_limit(text)))).wire_json()
    is { "kind": "over-limit", "at": Number(at, ..), .. }
  assert_eq(at, 10)
  assert_true(OverLimit(Song(EntryPeriod)).wire_json() is { "at": Null, .. })
}

///|
/// A `let` can spend the most in all its uses together and still not be in the
/// heaviest pattern. The way is of that one pattern, and says so.
test "the way is of one pattern, whatever heads the shares" {
  let over = over_limit(
    "let a = s(\"hh*64\").ply(12).fast(72);\n$: a\n$: a.rev()\n$: a.late(1/8)\n$: s(\"bd*64\").ply(12).fast(144)",
    catalog=@palette.Catalog::standard(),
  )
  assert_eq("\{over.heaviest[0].source}", "a (line 1)")
  debug_inspect(
    rows(over),
    content=(
      #|[
      #|  "5:4 s(\"bd*64\") 3",
      #|  "5:14 .ply(12) 11",
      #|  "5:22 .fast(144) 1231",
      #|  "2:4 4 patterns together 3081",
      #|]
    ),
  )
  assert_eq(
    over.step_lines()[0],
    "  How it adds up along the heaviest single pattern:",
  )
}

///|
test "a space or a comment after the dot is part of the call" {
  let use_ = explained(
    "s(\"hh*128\"). /* . */ ply(9) .\n  fast(5)",
    EventsPerBlock,
  )
  assert_eq(use_.steps.map(step => step.position.unwrap().at), [0, 11, 28])
}
