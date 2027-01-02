///|
/// The bound on notes at once, whether or not it is within the limit.
fn counted_notes(text : String, window : @pattern.QueryWindow) -> Double raise {
  let source = parse_play_source(text).unwrap_or_error()
  let uses = source.check_query_limits(window.span) catch {
    OverLimit(Song(Budget(use_))) if use_.budget is EventsPerBlock =>
      return match use_.usage {
        Measured(v) => v
        Overflow => 1.0 / 0.0
      }
    e => raise e
  }
  let events = uses.iter().find_first(u => u.budget is EventsPerBlock)
  match events.unwrap().explain().usage {
    Measured(v) => v
    Overflow => 1.0 / 0.0
  }
}

///|
/// The most notes that a window of a score meets, in windows that follow one
/// another and in those that straddle each quarter of a cycle.
fn met_notes(
  program : @score.ScoreReader,
  window : @pattern.QueryWindow,
) -> Int32 raise {
  let span = window.span
  let mut most = 0
  for quarter in 0..<17 {
    let at = @time.Rational(quarter.to_int64(), 4L)
    for back in [0L, 1L, 3L, 6L, 7L] {
      let start = at + @time.Rational(-back, 7L) * span
      let met = program.events(during=@time.Span(start, start + span))
      most = most.max(met.length())
    }
  }
  most
}

///|
fn random_layer(rng : SplitMix64) -> String {
  let atoms = [
    "s(\"hh*64\")", "s(\"bd ~ sd\")", "s(\"[bd, hh]*7\")", "s(\"bd(3,8)\")", "s(\"bd@3 hh\")",
    "chord(\"Am7 Dm7\")", "note(\"60\")",
  ]
  let steps = [
    ".ply(64)", ".ply(5)", ".ply(2)", ".fast(3)", ".fast(60)", ".fast(1.5)", ".slow(3)",
    ".slow(1.5)", ".rev()", ".iter(4)", ".scramble(4)", ".every(2, fast(2))", ".off(1/8, transpose(7))",
    ".jux(rev())", ".late(1/16)", ".degradeBy(0.2)", ".gain(sine)", ".s(\"bass pad\")",
  ]
  let mut text = atoms[rng.range(atoms.length())]
  for _ in 0..<(1 + rng.range(4)) {
    text = text + steps[rng.range(steps.length())]
  }
  text
}

///|
test "no window meets more notes than are counted, also where parts meet" {
  let rng : SplitMix64 = { state: 827UL, }
  let window = @pattern.QueryWindow::from_span(@time.Rational(1L, 90L)).unwrap()
  let mut judged = 0
  let mut close = 0
  for i in 0..<120 {
    let layer = random_layer(rng)
    let text = match i % 4 {
      0 => layer
      1 => "\{layer} + \{random_layer(rng)}"
      2 =>
        "song(section(\"a\",1,\{layer}),section(\"b\",1/2,\{random_layer(rng)}),part(\"p\",\"a\"),part(\"q\",\"a\"),part(\"r\",\"b\"),part(\"s\",\"a\",3/2))"
      _ =>
        "song(section(\"a\",1,\{layer}),part(\"p\",\"a\"),part(\"q\",\"a\")).repeat()"
    }
    let (met, counted) = try {
      let counted = counted_notes(text, window)
      // Denser scores take minutes and show nothing more.
      guard counted <= 256.0 else { continue }
      (notes_within_counts(text, counted, window), counted)
    } catch {
      OverLimit(_) => continue
      e => raise e
    }
    judged += 1
    if met >= 8 && met.to_double() * 2.0 >= counted {
      close += 1
    }
  }
  assert_true(judged > 100, msg="only \{judged} scores were judged")
  // A bound that is always far away would hide a mistake in it.
  assert_true(close > 20, msg="only \{close} counts were close")
}

///|
/// The notes that a window meets, which neither count may be below.
fn notes_within_counts(
  text : String,
  counted : Double,
  window : @pattern.QueryWindow,
) -> Int32 raise {
  let input = PlaybackInput::text(text)
  let met = met_notes(input.reader(), window)
  let compiled = finish_score(input, window~).cost.notes
  assert_true(
    met.to_double() <= counted && met <= compiled,
    msg="\{met} notes, \{counted} and \{compiled} counted: \{text}",
  )
  met
}

///|
test "a count covers a block that meets more than its width's share" {
  let window = @pattern.QueryWindow::from_span(@time.Rational(1L, 90L)).unwrap()
  // A block is 64/90 of a copy wide, and meets two where one ends.
  let split = "s(\"bd\").ply(64).rev()"
  assert_eq(notes_within_counts(split, counted_notes(split, window), window), 2)
  // A block is 1.5 cycles wide. From 3/4 of one it meets the full quarters of
  // two, though the cycles hold 64 notes each.
  let uneven = "s(\"[bd*64] ~ ~ ~\").rev().fast(135)"
  let met = notes_within_counts(uneven, counted_notes(uneven, window), window)
  assert_eq(met, 128)
}

///|
test "an export counts short parts over the whole block" {
  // Parts of 1/8 of a cycle hold 8 notes each. Half a cycle meets 32, and one
  // more where it cuts the first and the last.
  let parts = ["p", "q", "r", "s", "t", "u"].map(name => {
    "part(\"\{name}\",\"a\")"
  })
  let text = "song(section(\"a\",1/8,s(\"hh\").fast(64)),\{parts.join(",")})"
  let input = PlaybackInput::text(text)
  let window = @pattern.QueryWindow::from_span(@time.Rational(1L, 2L)).unwrap()
  let score = finish_score(
    input,
    window~,
    target=OfflineExport(until=@time.Rational(3L, 4L)),
  )
  let met = met_notes(input.reader(), window)
  assert_eq(met, 33)
  assert_true(met <= score.cost.notes, msg="\{score.cost.notes} counted")
}

///|
test "splitting notes and repeating a part do not count notes that no block meets" {
  let window = @pattern.QueryWindow::from_span(@time.Rational(1L, 90L)).unwrap()
  let roll = "s(\"hh*256\").ply(40)"
  let fast = counted_notes("s(\"hh\").fast(\{256*40})", window)
  assert_eq(counted_notes(roll, window), fast)
  let once = "song(section(\"a\",1,\{roll}),part(\"p\",\"a\"))"
  let twice = "song(section(\"a\",1,\{roll}),part(\"p\",\"a\"),part(\"q\",\"a\"))"
  let both = "song(section(\"a\",1,\{roll}),part(\"p\",\"a\",0),part(\"q\",\"a\",0))"
  assert_eq(counted_notes(once, window), fast)
  // The second part adds only the two notes that its own ends can cut.
  assert_eq(counted_notes(twice, window), fast + 2.0)
  assert_eq(counted_notes(both, window), fast * 2.0)
}

///|
test "the limit on notes at once is inclusive" {
  let cycle = @pattern.QueryWindow::from_span(one_cycle).unwrap()
  for row in [(2046, true), (2047, false)] {
    let (n, fits) = row
    let result = parse_play_source(
      "note(\"60\").fast(\{n})",
      query_window=cycle,
    )
    assert_eq(result is Ok(_), fits)
  }
}

///|
test "the compiled player returns the same rows and stays within its count when notes are split" {
  let rng : SplitMix64 = { state: 64UL, }
  let mut checked = 0
  for _ in 0..<40 {
    let text = random_layer(rng) + [".ply(3)", ".ply(64)"][rng.range(2)]
    try {
      ignore(check_program(text))
      checked += 1
    } catch {
      OverLimit(_) => ()
      e => raise e
    }
  }
  assert_true(checked > 25, msg="only \{checked} scores were checked")
}
