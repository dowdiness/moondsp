///|
/// The sounds of a text that can follow a phrase.
let with_effects : @sound.Catalog = {
  let add = (catalog : @sound.Catalog, name, inputs, needed) => {
    catalog.add_effect(@sound.Effect(name, inputs~, needed~, refusal=None))
  }
  add(@sound.Catalog::standard(), "echo", ["time"], 1)
  |> add("crunch", ["amount"], 1)
  |> add("soften", ["cutoff", "q"], 1)
  |> add("dull", [], 0)
  |> add("rev", [], 0)
}

///|
fn compile_places(text : String) -> CompiledScore raise {
  finish_score(PlaybackInput::text(text, catalog=with_effects))
}

///|
/// The effects of `text`, each with what it plays into and, for songs, its section, and
/// then the effect of each note of the first two cycles, by pitch.
fn places(text : String) -> String raise {
  let score = compile_places(text)
  let names = with_effects.effects()
  let { written, sections, } = score.places
  let name = i => {
    if i < 0 {
      "-"
    } else {
      "\{names[written[i].effect].name}\{i}"
    }
  }
  let effects = written
    .iter()
    .mapi((i, place) => {
      let section = if sections.length() > 1 { "@\{place.section}" } else { "" }
      "\{name(i)}\{section}>\{name(place.into)}"
    })
    .collect()
    .join(" ")
  let query = @build.query_buffer()
  let notes : Array[(Double, Int32)] = []
  let zero = @time.Rational(0L, 1L)
  let two = @time.Rational(2L, 1L)
  for part in 0..<sections.length().max(1) {
    let material = @build.material(score.program, part)
    for index in 0..<@read.member_count(material) {
      query_window(query, score, part, index, zero, two)
      for i in 0..<@build.row_count(query) {
        let row = @build.row(query, i)
        let place = @build.route_place(score.words, @build.row_route(row))
        let note = (row_note(row, score.words).pitch, place)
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
test "one written effect is one place, which all notes before it go into" {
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
    .map(places)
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
test "what changes notes and time keeps the place, a copy with a sound of its own has another" {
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
    ]
    .map(problem)
    .join("\n"),
    content=(
      #|echo0>- | 60:- 60:echo0
      #|echo0>- | 60:echo0 67:echo0
      #|echo0>- | 60:echo0
      #|echo0>- | 60:echo0 67:echo0
      #|echo0>- | 60:echo0 67:echo0
      #|echo0>- | 60:echo0 67:echo0
      #|crunch0>- echo1>crunch0 echo2>- | 60:echo2 67:echo1
      #|echo0>- | 60:- 67:echo0
      #|echo0>- | 60:echo0 67:echo0
      #|42 'echo' would play into this only in some cycles; write this for all cycles, or before 'echo'
      #|echo0>- | 63:echo0
      #|echo0>- echo1>- | 50:echo0 57:echo0 60:echo1 67:echo1
    ),
  )
}

///|
test "each section of a song has places of its own, and keeps them when it comes again" {
  inspect(
    places(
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
  let score = compile_places(
    "note(\"60\").echo(0.3).decay(0.2).dull().hold(0.1)",
  )
  let route = @build.route_root(score.words, score.words[15])
  let zero = @time.Rational(0L, 1L)
  assert_eq(
    routed_value(score.words, route, Decay, zero, zero).get(),
    Some(0.2),
  )
  assert_eq(routed_value(score.words, route, Hold, zero, zero).get(), Some(0.1))
}

///|
fn problem(text : String) -> String {
  try places(text) catch {
    Mistake(at, why) => "\{at} \{why}"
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
      "\{x}.echo(\"0.3 0.1\")",
      "\{x}.soften(900, sine)",
      "\{x}.echo(0.3",
      "\{x}.rev()",
      "\{x}.echo(0.3).gain(0.5)",
      "\{x}.echo(0.3).fadeOut(4)",
      "\{x}.echo(0.3).lpf(900)",
      "\{x}.echo(0.3).every(2, room(0.5))",
      "stack(\{x}.echo(0.3), \{x}).pan(0.1)",
      "\{x}.echo(0.3).jux(rev())",
      "\{x}.jux(echo(0.3))",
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
      #|16 'time' of 'echo' has to be one number; after a pattern, no pattern or signal can change it yet
      #|23 'q' of 'soften' has to be one number; after a pattern, no pattern or signal can change it yet
      #|15 unclosed '('
      #|11 'rev' is a method of Mini, and also a sound of this text; give the sound another name
      #|21 .gain after a sound of the text would be about the whole, tail included, which is not possible yet; write it before that sound
      #|21 .fadeOut after a sound of the text would be about the whole, tail included, which is not possible yet; write it before that sound
      #|21 .lpf after a sound of the text would be about the whole, tail included, which is not possible yet; write it before that sound
      #|30 .room after a sound of the text would be about the whole, tail included, which is not possible yet; write it before that sound
      #|40 .pan after a sound of the text would be about the whole, tail included, which is not possible yet; write it before that sound
      #|25 'rev' is a method of Mini, and also a sound of this text; give the sound another name
      #|11 .jux after a sound of the text would be about the whole, tail included, which is not possible yet; write it before that sound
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
  assert_eq(compile_places(doubled(6)).places.written.length(), 64)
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
        has_body=i == pool_of(with_effects.find("ping").unwrap().code()),
      )
    },
  )
  let result = text => {
    let input = PlaybackInput::text(text, catalog=with_effects)
    let job = compile_score(input, calibrated_window(), 48000, pools)
    try {
      while job.advance() is None {

      }
    } catch {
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
