///|
/// The sounds of a text that can follow a phrase.
let with_effects : @palette.Catalog = {
  let add = (catalog : @palette.Catalog, name, inputs : Array[(String, Bool)]) => {
    let inputs = inputs.map(input => @palette.EffectInput::{
      name: input.0,
      is_needed: input.1,
    })
    try! catalog.add_effect(@palette.Effect(name, inputs~, refusal=None))
  }
  add(@palette.Catalog::standard(), "echo", [("time", true)])
  |> add("crunch", [("amount", true)])
  |> add("soften", [("cutoff", true), ("q", false)])
  |> add("dull", [])
  |> add("rev", [])
}

///|
fn compile_with_effects(text : String) -> CompiledScore raise {
  finish_score(PlaybackInput::text(text, catalog=with_effects))
}

///|
/// The effects of `text`, each with what it plays into, how many marks it has if more than
/// one and, for songs, its section, and then the effect of each note of the first two
/// cycles, by pitch.
fn effects(text : String) -> String raise {
  let score = compile_with_effects(text)
  let names = with_effects.effects()
  let { written, sections, } = score.effects
  let name = (number : Int32?) => {
    match number {
      None => "-"
      Some(i) => "\{names[written[i].effect].name}\{i}"
    }
  }
  let effects = written
    .iter()
    .mapi((i, effect) => {
      let section = if sections.length() > 1 {
        "@\{effect.section}"
      } else {
        ""
      }
      let ways = if effect.marks.length() > 1 {
        " by \{effect.marks.length()} ways"
      } else {
        ""
      }
      "\{name(Some(i))}\{section}>\{name(effect.plays_into)}\{ways}"
    })
    .collect()
    .join(" ")
  let query = @build.query_buffer()
  let notes : Array[(Double, Int32?)] = []
  let zero = @time.Rational(0L, 1L)
  let two = @time.Rational(2L, 1L)
  for part in 0..<sections.length().max(1) {
    let material = @build.part_content(score.program, part)
    for index in 0..<@read.member_count(material) {
      query_window(query, score, part, index, zero, two)
      for i in 0..<@build.note_count(query) {
        let row = @build.note(query, i)
        let effect = @build.effect_on_route(score.words, @build.note_route(row))
        let note = (row_note(row, score.words).pitch, effect)
        if !notes.contains(note) {
          notes.push(note)
        }
      }
    }
  }
  notes.sort()
  "\{effects} | \{notes.map(note => "\{note.0}:\{name(note.1)}").join(" ")}"
}

///|
test "all notes before a written effect go into the same one" {
  let x = "note(\"60 [62,64]\")"
  inspect(
    [
      "\{x}.echo(0.3)",
      "stack(\{x}, note(\"50\")).echo(0.3)",
      "stack(\{x}.echo(0.3), note(\"50\").echo(0.3))",
      "stack(\{x}.echo(0.3), note(\"50\"))",
      "let p = \{x}.echo(0.3); stack(p, p)",
      "let p = \{x}; stack(p.echo(0.3), p)",
      "let p = \{x}.echo(0.3); let q = stack(p, p); stack(q, p)",
      "\{x}.echo(0.3).echo(0.07)",
      "stack(\{x}.crunch(2), note(\"50\")).echo(0.3)",
      "$: \{x}.echo(0.3)\n$: note(\"50\").dull()",
    ]
    .map(effects)
    .join("\n"),
    content=(
      #|echo0>- | 60:echo0 62:echo0 64:echo0
      #|echo0>- | 50:echo0 60:echo0 62:echo0 64:echo0
      #|echo0>- echo1>- | 50:echo0 60:echo1 62:echo1 64:echo1
      #|echo0>- | 50:- 60:echo0 62:echo0 64:echo0
      #|echo0>- echo1>- | 60:echo0 60:echo1 62:echo0 62:echo1 64:echo0 64:echo1
      #|echo0>- | 60:- 60:echo0 62:- 62:echo0 64:- 64:echo0
      #|echo0>- echo1>- echo2>- | 60:echo0 60:echo1 60:echo2 62:echo0 62:echo1 62:echo2 64:echo0 64:echo1 64:echo2
      #|echo0>- echo1>echo0 | 60:echo1 62:echo1 64:echo1
      #|echo0>- crunch1>echo0 | 50:echo0 60:crunch1 62:crunch1 64:crunch1
      #|dull0>- echo1>- | 50:dull0 60:echo1 62:echo1 64:echo1
    ),
  )
}

///|
test "what changes notes and time keeps the effect, a copy with a sound of its own has another" {
  let x = "note(\"60\")"
  inspect(
    [
      "\{x}.every(2, echo(0.3))",
      "\{x}.echo(0.3).every(2, transpose(7))",
      "\{x}.echo(0.3).every(2, fast(2))",
      "\{x}.echo(0.3).superimpose(transpose(7))",
      "\{x}.echo(0.3).off(1/8, transpose(7))",
      "\{x}.echo(0.3).off(1/8, transpose(7).decay(0.1).fast(2))",
      "\{x}.echo(0.3).superimpose(transpose(7).crunch(2))",
      "\{x}.superimpose(transpose(7).echo(0.3))",
      "\{x}.gain(0.5).superimpose(transpose(7).gain(0.2)).echo(0.3)",
      "\{x}.echo(0.3).superimpose(every(2, crunch(2)))",
      "\{x}.echo(0.3).transpose(3).late(1/4).s(\"ping\").ply(2)",
      "stack(\{x}.echo(0.3), note(\"50\").echo(0.1)).every(2, transpose(7))",
      "\{x}.echo(0.3).every(2, gain(0.2))",
      "\{x}.echo(0.3).superimpose(gain(0.2))",
      "\{x}.echo(0.3).off(1/8, transpose(7).lpf(900))",
      "\{x}.echo(0.3).jux(transpose(7))",
      "\{x}.jux(transpose(7).echo(0.3))",
      "\{x}.jux(transpose(7)).echo(0.3)",
      "\{x}.echo(0.3).jux(transpose(7)).crunch(2)",
      "\{x}.echo(0.3).superimpose(jux(transpose(7)))",
    ]
    .map(problem)
    .join("\n"),
    content=(
      #|echo0>- | 60:- 60:echo0
      #|echo0>- by 2 ways | 60:echo0 67:echo0
      #|echo0>- by 2 ways | 60:echo0
      #|echo0>- by 2 ways | 60:echo0 67:echo0
      #|echo0>- by 2 ways | 60:echo0 67:echo0
      #|echo0>- by 2 ways | 60:echo0 67:echo0
      #|crunch0>- echo1>crunch0 echo2>- | 60:echo2 67:echo1
      #|echo0>- | 60:- 67:echo0
      #|echo0>- | 60:echo0 67:echo0
      #|42 'echo' would play into this only in some cycles; write this for all cycles, or before 'echo'
      #|echo0>- | 63:echo0
      #|echo0>- by 2 ways echo1>- by 2 ways | 50:echo0 57:echo0 60:echo1 67:echo1
      #|echo0>- by 2 ways | 60:echo0
      #|echo0>- echo1>- | 60:echo0 60:echo1
      #|echo0>- echo1>- | 60:echo1 67:echo0
      #|echo0>- echo1>- | 60:echo1 67:echo0
      #|echo0>- | 60:- 67:echo0
      #|echo0>- | 60:echo0 67:echo0
      #|crunch0>- echo1>crunch0 echo2>crunch0 | 60:echo2 67:echo1
      #|echo0>- echo1>- echo2>- | 60:echo1 60:echo2 67:echo0
    ),
  )
}

///|
test "each section of a song has effects of its own, and keeps them when it comes again" {
  inspect(
    effects(
      "let p = note(\"60\").echo(0.3); song(section(\"a\", 1, p), section(\"b\", 1, stack(p, note(\"50\"))), part(\"1\", \"a\"), part(\"2\", \"b\"), part(\"3\", \"a\"))",
    ),
    content=(
      #|echo0@0>- echo1@1>- | 50:- 60:echo0 60:echo1
    ),
  )
}

///|
test "a note keeps its controls and its order among effects" {
  // The first is read for the notes, whatever stands between.
  let score = compile_with_effects(
    "note(\"60\").echo(0.3).decay(0.2).dull().hold(0.1)",
  )
  let q = @build.query_buffer()
  let b = @build.control_reader()
  assert_eq(query_control_at(q, b, score, Decay, 0L, 1L, 0L).get(), Some(0.2))
  assert_eq(query_control_at(q, b, score, Hold, 0L, 1L, 0L).get(), Some(0.1))
}

///|
test "what is about sound is read by the notes up to the first effect only" {
  let q = @build.query_buffer()
  let b = @build.control_reader()
  let read = (text : String, key) => {
    let score = compile_with_effects(text)
    let route = @build.ScoreTables(score.words).part(0).route
    let value = query_control_at(q, b, score, key, 0L, 1L, 0L).get()
    (value, @build.follower_read_cost(score.words, route, [key]) > 0)
  }
  let x = "note(\"60\")"
  assert_eq(
    read("\{x}.gain(0.5).echo(0.3).gain(0.25)", Gain),
    (Some(0.5), false),
  )
  assert_eq(read("\{x}.echo(0.3).gain(cosine)", Gain), (None, false))
  assert_eq(read("\{x}.gain(cosine).echo(0.3)", Gain), (Some(1.0), true))
  assert_eq(read("\{x}.echo(0.3).speed(cosine)", Speed), (Some(1.0), true))
}

///|
test "all values of effects are reads, and what reads most is named" {
  let of = (text : String) => {
    let score = compile_with_effects(text)
    score.cost.reads
  }
  let x = "note(\"60\")"
  // The clock of the mark is one read. A pattern of two values is read on that clock
  // again, compares once and takes one of them. A gain is a link, its clock and the same.
  let bare = of("\{x}.echo(0.3)")
  assert_eq(of("\{x}.echo(\"0.3 0.1\")") - bare, 4)
  // Of two, the inner one reads up to the mark of the other.
  assert_eq(of("\{x}.echo(0.3).echo(0.1)") - bare, 2)
  let score = compile_with_effects(
    "\{x}.echo(0.3).gain(sine).lpf(sine.range(200, 900))",
  )
  let reads = score.spendings
    .iter()
    .find_first(spending => spending.budget is BlockReads)
  let shares = reads.unwrap().explain().heaviest
  inspect(
    shares.iter().map(share => "\{share.source}").join(", "),
    content=(
      #|values of .echo
    ),
  )
}

///|
fn problem(text : String) -> String {
  try effects(text) catch {
    Mistake(at, why) | Answered(at, why, _) => "\{at} \{why}"
    error => "\{error}"
  } noraise {
    found => found
  }
}

///|
test "what cannot be played yet, or never, says why" {
  let x = "note(\"60\")"
  inspect(
    [
      "\{x}.echo()",
      "\{x}.echo(0.3, 2)",
      "\{x}.dull(1)",
      "\{x}.soften(900, 1, 2)",
      "\{x}.echo(\"0.3 ~\")",
      "\{x}.echo(\"0.3(3,8)\")",
      "\{x}.soften(900, \"~\")",
      "\{x}.soften(900, \"1 ~\")",
      "\{x}.echo(\"0.3 x\")",
      "\{x}.echo(\"sine\")",
      "\{x}.echo(0.3",
      "\{x}.rev()",
      "\{x}.echo(0.3).jux(rev())",
      "\{x}.echo(0.3).room(0.5).crunch(2)",
      "\{x}.room(0.5).echo(0.3)",
      "stack(\{x}, \{x}.delay(0.2)).crunch(2)",
      "\{x}.echo(0.3).every(2, crunch(2))",
      "\{x}.eccho(0.3)",
      "s(\"echo\")",
    ]
    .map(problem)
    .join("\n"),
    content=(
      #|11 'echo' needs a value for 'time'
      #|21 'echo' takes one value: time
      #|16 'dull' takes no value
      #|26 'soften' takes 2 values: cutoff, q
      #|16 'time' of 'echo' has no value while this pattern rests; give it one in every step, or give 'time' a value of its own
      #|16 'time' of 'echo' has no value while this pattern rests; give it one in every step, or give 'time' a value of its own
      #|23 this pattern has no value for 'q'
      #|soften0>- | 60:soften0
      #|21 expected number
      #|17 Remove the quotes around 'sine' to use it as a control signal.
      #|15 unclosed '('
      #|11 'rev' is a method of Mini, and also a sound of this text; give the sound another name
      #|25 'rev' is a method of Mini, and also a sound of this text; give the sound another name
      #|31 'crunch' cannot follow .room or .delay yet; leave them out, or give them to a pattern of its own
      #|21 'echo' cannot follow .room or .delay yet; leave them out, or give them to a pattern of its own
      #|41 'crunch' cannot follow .room or .delay yet; leave them out, or give them to a pattern of its own
      #|30 'echo' would play into this only in some cycles; write this for all cycles, or before 'echo'
      #|11 unknown method 'eccho'; did you mean '.echo'?
      #|3 a note cannot play 'echo': it works on what stands before it, as in note("c4").echo()
    ),
  )
}

///|
test "64 effects are the most, counted with names written out" {
  let doubled = (times : Int32) => {
    let names = Array::makei(times, i => "let p\{i + 1} = stack(p\{i}, p\{i}); ").join(
      "",
    )
    "let p0 = note(\"60\").echo(0.3); \{names}p\{times}"
  }
  assert_eq(compile_with_effects(doubled(6)).effects.written.length(), 64)
  inspect(
    problem(doubled(7)),
    content=(
      #|20 a score can have 64 sounds after patterns, with the patterns that names stand for written out
    ),
  )
  inspect(
    problem(doubled(12)),
    content=(
      #|position 326: the score is over the limit for notation
    ),
  )
}

///|
test "an instrument whose notes ring in one body goes nowhere else" {
  let pools : ReadOnlyArray[@compiled.PoolProfile] = ReadOnlyArray::makei(
    pool_count,
    i => {
      @compiled.PoolProfile(
        keys=score_controls,
        max_voices=1,
        has_body=i ==
          INSTRUMENT_BASE + with_effects.find("ping").unwrap().code(),
      )
    },
  )
  let result = text => {
    let input = PlaybackInput::text(text, catalog=with_effects)
    try ignore(compile_score(input, calibrated_window(), 48000, pools)) catch {
      problem => "\{problem}"
    } noraise {
      _ => "plays"
    }
  }
  inspect(
    [
      "note(\"60\").s(\"ping\")", "note(\"60\").s(\"triangle\").echo(0.3)", "note(\"60\").s(\"ping\").echo(0.3)",
      "note(\"60 62\").s(\"ping triangle\").echo(0.3)",
    ]
    .map(result)
    .join("\n"),
    content=(
      #|plays
      #|plays
      #|position 21: 'echo' cannot follow 'sampler', whose notes all ring in one body
      #|position 33: 'echo' cannot follow 'sampler', whose notes all ring in one body
    ),
  )
}

///|
test "a score whose effects read too much is refused by their name" {
  // Each gain is read on its own clock, through all that moves it. No note reads them.
  let gains = ".gain(sine)".repeat(12)
  let moves = ".late(1)".repeat(12)
  let phrase = "note(\"60\").echo(0.3)\{gains}\{moves}"
  let text = "let p = \{phrase}; stack(\{Array::make(60, "p").join(", ")})"
  let over = try compile_with_effects(text) catch {
    SourceProblem::OverLimit(Budget(over)) => over
    error => raise error
  } noraise {
    score => fail("not refused: \{score.cost.reads}")
  }
  inspect(
    over,
    content=(
      #|the score is over the limit for control reads (43980 of 8192, 536%)
      #|  The largest shares come from:
      #|    p (line 1)       395%
      #|    values of .echo  141%
    ),
  )
}

///|
test "an effect that comes, goes or changes does not start a ramp again" {
  // `with_effects` has one that is called `rev`.
  let mut catalog = @palette.Catalog::standard()
  for name in ["echo", "dull"] {
    let effect = with_effects.effects().iter().find_first(it => it.name == name)
    catalog = catalog.add_effect(effect.unwrap())
  }
  let compiled = text => {
    finish_score(PlaybackInput::text(text, catalog~)).program
  }
  let goes_on = (before : String, after : String) => {
    let found = @build.compare_scores(compiled(before), compiled(after))
    guard @build.loop_predecessors(found) is Some(predecessors) else {
      fail("not two patterns")
    }
    let since = FixedArray::make(@build.MEMBER_LIMIT, 0L)
    let count = @build.inherit_ticks(
      predecessors,
      FixedArray::make(@build.MEMBER_LIMIT, 7L),
      since,
      0L,
    )
    count > 0 && since[:count].iter().all(tick => tick == 7L)
  }
  let effects = [
    "", ".echo(0.3)", ".echo(0.5)", ".echo(\"0.3 0.5\")", ".dull()", ".echo(0.3).dull()",
  ]
  let phrase = "note(\"60 64\").lpf(ramp.range(200, 4000).slow(4))"
  let restarted = []
  // `@` is where the effect stands.
  for
    text in [
      "PHRASE@", "PHRASE@.jux(rev())", "PHRASE.jux(rev()@)", "PHRASE.jux(rev())@",
      "PHRASE@.jux(fast(2)).jux(rev())", "PHRASE.jux(jux(rev()@))", "PHRASE.every(2, jux(rev()@))",
      "PHRASE@.jux(rev()).slice(2, \"0 1\")", "PHRASE@.jux(rev()).fast(2)", "PHRASE@.every(2, rev())",
      "PHRASE.every(2, rev()@)", "PHRASE@.superimpose(fast(2))", "PHRASE@.off(1/8, transpose(7))",
      "PHRASE@.fast(2)", "PHRASE@.slow(3)", "PHRASE@.late(1/8)", "PHRASE@.rev()",
      "PHRASE@.iter(2)", "PHRASE@.ply(2)", "PHRASE@.loopCycle(1)", "PHRASE@.scramble(4)",
      "PHRASE@.degradeBy(0.4)", "PHRASE@.s(\"bass pad\")", "PHRASE@.slice(2, \"0 1\")",
      "PHRASE@.gain(sine)", "stack(PHRASE@, note(\"67\"))", "let p = PHRASE@; stack(p, p.jux(fast(2)))",
    ] {
    let text = text.replace_all(old="PHRASE", new=phrase)
    let with_effect = effect => text.replace(old="@", new=effect)
    for before in effects {
      for after in effects {
        if !goes_on(with_effect(before), with_effect(after)) {
          restarted.push("\{text}: \{before} -> \{after}")
        }
      }
    }
    // The check can fail, as other notes do start it again.
    let other = with_effect("").replace_all(old="60 64", new="60 65")
    assert_false(goes_on(with_effect(""), other))
  }
  assert_eq(restarted.join("\n"), "")
}
