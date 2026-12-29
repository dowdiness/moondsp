///|
/// The most of a score that a block of 128 frames at 48 kHz can play.
fn block_window() -> @pattern.QueryWindow {
  @pattern.QueryWindow::from_span(@time.Rational(1L, 90L)).unwrap()
}

///|
/// What the draft check says of a score that is over a limit.
fn over_limit(text : String) -> BudgetUse raise {
  match Draft(text).check_playback_within(block_window()) {
    Err({ problem: OverLimit(Budget(over)), .. }) => over
    _ => fail("expected a refusal: \{text}")
  }
}

///|
/// Its spending of `budget`, explained, for a score that plays.
fn explained(text : String, budget : PlaybackBudget) -> BudgetUse raise {
  Draft(text).check_playback_within(block_window()).unwrap().spendings
  .iter()
  .find_first(spending => spending.budget == budget)
  .unwrap()
  .explain()
}

///|
/// The steps without what the lines are padded with.
fn rows(use_ : BudgetUse) -> Array[String] {
  use_.steps
  .iter()
  .map(step => {
    let place = match step.position {
      Some({ line, column, .. }) => "\{line}:\{column}"
      None => "-"
    }
    let count = match step.usage {
      Measured(used) => format_bound_number(used)
      Overflow => "overflow"
    }
    "\{place} \{step.code} \{count}"
  })
  .collect()
}

///|
/// A block is 1/90 of a cycle at most. Its ends cut into two notes, whatever
/// splits them: 64/90 + 2, 64*12/90 + 2, 4 times that share, 8 times that.
test "each call counts what the score would spend if it ended there" {
  let over = over_limit(
    "let g = s(\"hh*64\").ply(12).fast(4).fast(8); $: g\n$: s(\"bd*4\")",
  )
  debug_inspect(
    rows(over),
    content=(
      #|[
      #|  "1:9 s(\"hh*64\") 3",
      #|  "1:19 .ply(12) 11",
      #|  "1:27 .fast(4) 37",
      #|  "1:35 .fast(8) 276",
      #|]
    ),
  )
  // The kick is 2 of the 278, too few for a step.
  assert_eq(over.figures(), "278 of 256")
  assert_eq(OverLimit(Budget(over)).at(), Some(34))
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
  let steps = info.sources.cost_steps(QueryWork, 1.0)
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
    let use_ = explained("s(\"bd hh\")\{call}", QueryWork)
    assert_eq(use_.steps.length(), 2)
    assert_eq(use_.steps[1].code, call)
    assert_eq(use_.steps[1].usage, use_.usage)
  }
}

///|
test "a stack goes on with its heaviest pattern" {
  let heavy = "s(\"hh*128\").ply(45)"
  let texts = [
    "stack(s(\"bd\"), \{heavy}, \{heavy}, s(\"sd\"), \{heavy}, \{heavy}, \{heavy})",
    "$: s(\"bd\")\n$: \{heavy}\n$: \{heavy}\n$: \{heavy}\n$: \{heavy}\n$: \{heavy}\n$: s(\"sd\")",
    "s(\"bd\") + \{heavy} + \{heavy} + \{heavy} + \{heavy} + \{heavy} + s(\"sd\")",
  ]
  for text in texts {
    let over = over_limit(text)
    let steps = over.steps
    assert_eq(steps.length(), 3)
    assert_eq(steps[1].code, ".ply(45)")
    assert_eq(steps[2].code, "7 patterns together")
    assert_eq(steps[2].usage, over.usage)
  }
}

///|
test "parts that sound together are the last step, in no one place" {
  let parts = Array::makei(96, i => "part(\"p\{i}\",\"a\",0)").join(",")
  let over = over_limit("song(section(\"a\",4,s(\"bd*256\")),\{parts})")
  debug_inspect(
    rows(over),
    content=(
      #|["1:20 s(\"bd*256\") 5", "- 96 parts together 466"]
    ),
  )
  assert_true(OverLimit(Budget(over)).at() is None)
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
test "prop: the way ends about where the whole is, and each step tells something" {
  let call = @cqc.elements([
    ".ply(3)", ".fast(5)", ".slow(3)", ".rev()", ".off(1/8, transpose(7))", ".superimpose(fast(2))",
    ".jux(rev())", ".every(3, ply(4))", ".transpose(12)", ".gain(sine)", ".degradeBy(0.3)",
    ".room(0.2)", ".s(\"pad\")",
  ])
  let gen = call
    .array_with_size(5)
    .zip(@cqc.elements(["pattern", "stack", "song"]))
    .zip(@cqc.elements([EventsPerBlock, QueryWork, TimePrecision]))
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
        Err({ problem: OverLimit(Budget(over)), .. }) => over
        Err({ problem: OverLimit(_), .. }) => return true
        Err(_) => return false
      }
      let near = (a : BudgetUsage, b : BudgetUsage) => {
        a.ratio(1.0) < b.ratio(1.0) * STEP_FACTOR &&
        b.ratio(1.0) < a.ratio(1.0) * STEP_FACTOR
      }
      let usages = use_.steps.map(step => step.usage)
      if usages.is_empty() {
        // Where the parts stand in the song can need the finest time.
        return budget is TimePrecision &&
          around == "song" &&
          use_.heaviest is [{ source: Section(_), .. }]
      }
      let last = usages[usages.length() - 1]
      let tells = for i in 1..<usages.length() {
        if near(usages[i - 1], usages[i]) {
          break false
        }
      } nobreak {
        true
      }
      // A song and a stack can hold a little beside the heaviest way.
      tells &&
      (near(last, use_.usage) || (last is Overflow && use_.usage is Overflow))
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
    let (_, _, compiled) = PreparedScore::from_input(
      draft.prepare_playback().unwrap(),
    ).compile(request)
    let use_ = compiled
      .iter()
      .find_first(spending => spending.budget == EventsPerBlock)
      .unwrap()
      .explain()
    assert_eq(rows(use_), rows(explained(text, EventsPerBlock)))
    assert_eq(use_.steps.length(), 2)
  }
}
