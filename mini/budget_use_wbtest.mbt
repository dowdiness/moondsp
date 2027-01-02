///|
fn request() -> @compiled.Request {
  @compiled.Request(window=calibrated_window(), hz=48000, pools=[])
}

///|
/// What a player measures when it checks the draft and then compiles it.
fn admit(draft : Draft) -> Array[@song.Spending] raise {
  let request = request()
  let { spendings, .. } = match draft.check_playback_within(request.window) {
    Ok(playable) => playable
    Err(diagnostic) => raise diagnostic.problem
  }
  let input = draft.playback_input().unwrap()
  let song = input.to_song()
  let (_, _, compiled) = song.compile(request) catch {
    err => raise SourceProblem::from_song(err)
  }
  [..spendings, ..compiled]
}

///|
test "a score that is not checked as text may still look up only so much in a block" {
  // 1,000 steps in each cycle, and 2/45 of a cycle in a block.
  let song = times => {
    PlaybackInput::text("note(\"60\{" ~".repeat(999)}\").fast(\{times})").to_song()
  }
  ignore(song(290).compile(request()))
  let over = try song(720).compile(request()) catch {
    @song.SongProblem::OverLimit(Budget(over)) => over
    error => raise error
  } noraise {
    _ => fail("expected a refusal")
  }
  assert_eq(over.budget, QueryCalls)
  assert_eq(over.limit, 28000.0)
}

///|
/// What the source spends, or `None` when it is refused.
fn spendings_of(text : String) -> Array[@song.Spending]? raise {
  let spendings = admit(Draft(text)) catch {
    SourceProblem::OverLimit(Song(Budget(_))) => return None
    error => raise error
  }
  Some(nearest_limits(spendings))
}

///|
test "prop: an accepted score is within every budget it reports" {
  let gen_layer = @cqc.elements([
    "s(\"bd\")", "s(\"hh*16\").lpf(sine.range(300, 3000))", "note(\"C4 [E4 G4]\").s(\"pad\").ply(8)",
    "chord(\"Dm9 G13\").slow(3.5).gain(saw)", "s(\"bd*64\").every(3, rev())",
  ])
  let gen = @cqc.int_range(1, 24, inclusive=false)
    .flat_map(n => gen_layer.array_with_size(n))
    .zip(@cqc.elements([false, true]))
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (layers, as_song) = t
      let text = if as_song {
        "song(section(\"a\", 4, stack(\{layers.join(",")})), section(\"b\", 1/3, \{layers[0]}), part(\"p\", \"a\"), part(\"q\", \"b\"), part(\"r\", \"a\"))"
      } else {
        layers.map(layer => "$: \{layer}\n").join("")
      }
      match (spendings_of(text) catch { _ => return false }) {
        None => true
        Some(uses) => {
          let budgets = Set(uses.map(use_ => use_.budget))
          budgets.length() == uses.length() &&
          uses.length() == 13 &&
          uses.iter().all(use_ => use_.ratio() <= 1.0) &&
          uses.map(use_ => -use_.ratio()).is_sorted()
        }
      }
    }),
    max_success=60,
  )
}

///|
test "the nearest budget is the one that refuses the next larger score" {
  let pads = (n : Int32) => {
    "stack(\{Array::make(n, "note(\"C4\").s(\"pad\").lpf(900).gain(0.1).ply(1024)").join(",")})"
  }
  let mut nearest = None
  let mut size = 1
  while spendings_of(pads(size)) is Some(uses) {
    nearest = Some(uses[0].budget)
    size += 1
  }
  let over = try admit(Draft(pads(size))) catch {
    SourceProblem::OverLimit(Song(Budget(over))) => over
    error => raise error
  } noraise {
    _ => fail("expected a refusal")
  }
  assert_eq(Some(over.budget), nearest)
  assert_true(size > 2)
}

///|
/// What spends the most events in the source.
fn heaviest_of(text : String) -> String raise {
  let uses = spendings_of(text).unwrap()
  let events = uses
    .iter()
    .find_first(u => u.budget == EventsPerBlock)
    .unwrap()
    .explain()
  "\{events.heaviest[0].source}"
}

///|
test "a budget names what spends it as the layers are named" {
  let named = [
    "// a comment\n$: s(\"bd\")\n\n$: s(\"hh*64\").ply(2)", "stack(s(\"bd\"),\n s(\"hh*64\").ply(2)).room(0.2)",
    "s(\"bd\") +\n s(\"hh*64\").ply(2)", "let fast = s(\"hh*64\").ply(2);\nstack(s(\"bd\"), fast)",
  ]
  debug_inspect(
    named.map(heaviest_of),
    content=(
      #|[
      #|  "s(\"hh*64\").ply(2) (line 4)",
      #|  "s(\"hh*64\").ply(2) (line 2)",
      #|  "s(\"hh*64\").ply(2) (line 2)",
      #|  "fast (line 1)",
      #|]
    ),
  )
  for text in named {
    let layers = Draft(text).check_playback_within(calibrated_window()).unwrap().info
    let source = heaviest_of(text)
    assert_true(
      layers.layers().iter().any(layer => source.has_prefix(layer.name())),
    )
  }
}

///|
test "prop: a limit never names another branch than the heavy one" {
  let around = @cqc.elements([
    "", ".transpose(12)", ".every(2, rev())", ".every(3, transpose(7))", ".jux(fast(2))",
    ".jux(rev()).transpose(-5)", ".gain(sine)", ".room(0.2).slow(2)", ".s(\"pad\")",
  ])
  let gen = @cqc.int_range(2, 7, inclusive=false)
    .flat_map(n => {
      @cqc.int_range(0, n, inclusive=false).map(heavy => (n, heavy))
    })
    .zip(around)
    .zip(@cqc.elements([false, true]))
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (((n, heavy), around), as_song) = t
      let branches = Array::makei(n, i => {
        if i == heavy {
          "note(\"C4*32\").ply(2)"
        } else {
          "note(\"C\{i}\")"
        }
      })
      let stack = "stack(\n\{branches.join(",\n")})\{around}"
      let (text, place) = if as_song {
        ("song(section(\"a\", 4, \{stack}), part(\"p\", \"a\"))", " in a")
      } else {
        (stack, "")
      }
      guard (spendings_of(text) catch { _ => return false }) is Some(uses) else {
        return false
      }
      let events = uses.iter().find_first(u => u.budget == EventsPerBlock)
      // What is compiled inside `.every` or `.jux` counts as one.
      let merged = around.has_prefix(".every") || around.has_prefix(".jux")
      match events.unwrap().explain().heaviest[:] {
        [] => merged
        [first, ..] =>
          match first.source {
            Section(_) => merged && as_song
            source =>
              "\{source}" ==
              "note(\"C4*32\").ply(2)\{place} (line \{heavy + 2})"
          }
      }
    }),
    max_success=150,
  )
}

///|
test "a stack that a transform makes has no branches to name" {
  let uses = spendings_of("stack(s(\"bd\"), s(\"hh*64\")).superimpose(fast(2))").unwrap()
  assert_true(uses.iter().all(use_ => use_.explain().heaviest.is_empty()))
}

///|
test "only what is written apart is a branch" {
  let names = (text : String) => {
    let info = Draft(text).check_playback_within(calibrated_window()).unwrap().info
    info.layers().map(layer => layer.name())
  }
  assert_eq(names("s(\"bd\").off(1/8, fast(2))"), [
    "s(\"bd\").off(1/8, fast(2))",
  ])
  assert_eq(names("s(\"bd\").superimpose(fast(2))"), [
    "s(\"bd\").superimpose(fast(2))",
  ])
  assert_eq(names("$: stack(s(\"bd\"), s(\"hh\"))"), ["s(\"bd\")", "s(\"hh\")"])
  assert_eq(names("$: stack(s(\"bd\"), s(\"hh\"))\n$: s(\"cp\")"), [
    "stack(s(\"bd\"), s(\"hh\"))", "s(\"cp\")",
  ])
  assert_eq(names("stack(s(\"bd\"), s(\"hh\")).every(2, rev()).jux(fast(2))"), [
    "s(\"bd\")", "s(\"hh\")",
  ])
  assert_eq(
    names(
      "let c = chord(\"Cm9\");\n$: c.range(\"C2 C4\")\n$: c.spacing(\"drop2\")\n$: chord(\"G7\").range(\"C4 C6\")",
    ),
    [
      "c", "c.range(\"C2 C4\")", "c.spacing(\"drop2\")", "chord(\"G7\").range(\"C4 C6\")",
    ],
  )
  assert_eq(names("stack(s(\"bd\"), s(\"hh\")).jux(off(1/8, rev()))"), [
    "stack(s(\"bd\"), s(\"hh\")).jux…",
  ])
}

///|
test "a song names the stretch where it spends the most" {
  let uses = spendings_of(
    "song(section(\"a\", 4, s(\"bd\")), section(\"b\", 4, stack(s(\"hh*64\"), s(\"bd*64\"))), part(\"p\", \"a\"), part(\"q\", \"b\"))",
  ).unwrap()
  let events = uses.iter().find_first(u => u.budget == EventsPerBlock).unwrap()
  // One block holds the last note of the first part and the first of the next.
  assert_eq(events.explain().place(), Some("around cycle 4"))
}

///|
test "prop: no share of a budget passes what the score spends of it" {
  let gen_layer = @cqc.elements([
    "s(\"bd,hh*4\").every(3,off(1/4,rev()).gain(0.5)).slice(4,\"0 2 1\")", "note(\"C4 [E4 G4] ~ B4@3\").off(1/8,transpose(7).fast(2))",
    "v.superimpose(fast(2)).jux(rev())", "s(\"hh*16\").ply(4)", "stack(v,s(\"cp*3\")).rev()",
  ])
  @qc.quick_check(
    @qc.forall(gen_layer.array_with_size(3).zip(gen_layer.array_with_size(2)), t => {
      let (a, b) = t
      let text = "let v = s(\"[bd,sd]*4\");\nsong(section(\"a\",1,stack(\{a.join(",")})),section(\"b\",1/3,\{b.join("+")}),section(\"c\",1,\{a[0]}),part(\"p\",\"a\"),part(\"q\",\"b\"),part(\"r\",\"c\"))"
      guard (spendings_of(text) catch { _ => return false }) is Some(uses) else {
        return true
      }
      uses
      .iter()
      .all(spending => {
        let explained = spending.explain()
        let usage = explained.usage
        let heaviest = explained.heaviest
        heaviest.iter().all(share => share.usage <= usage)
      })
    }),
    max_success=60,
  )
}
