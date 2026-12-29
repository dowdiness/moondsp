///|
/// What a score is refused with: the source from the mistake on, and the names in
/// its answer.
fn answer_to(source : String) -> (String, Array[String]) raise {
  guard @mini.Draft(source).state().diagnostic() is Some({ problem, .. }) else {
    fail("accepted: \{source}")
  }
  guard problem.at() is Some(at) else { fail("\{source}: \{problem}") }
  let names = match problem {
    Answered(_, _, Meant(calls)) => calls.map(call => call.name)
    Answered(_, _, Among(calls)) => ["among", ..calls.map(call => call.name)]
    _ => []
  }
  (source[at:].to_owned(), names)
}

///|
/// Musicians' words are looked for in the descriptions, so rewriting one can lose
/// them. The last ones mean nothing here, or too much, and must find nothing.
test "the words of musicians lead to methods" {
  for
    case in [
      ("reverb", ["room"]),
      ("wet", ["room"]),
      ("volume", ["gain"]),
      ("amp", ["gain"]),
      ("panning", ["pan"]),
      ("cutoff", ["lpf", "hpf"]),
      ("echo", ["delay", "off"]),
      ("reverse", ["rev", "speed"]),
      ("sidechain", ["duck"]),
      ("probability", ["scramble", "degradeBy"]),
      ("chop", ["slice"]),
      ("stutter", ["ply"]),
      ("sometimes", ["degradeBy", "every"]),
      ("lead", ["voiceLead"]),
      ("ROOM", ["room"]),
      ("gian", ["gain"]),
      ("starts", ["iter", "attack", "begin"]),
      ("send", []),
      ("plate", []),
      ("n", []),
      ("note", []),
      ("the", []),
    ] {
    let (word, expected) = case
    let (_, names) = answer_to("s(\"bd\").\{word}(1)")
    let names = if names is ["among", ..] { [] } else { names }
    assert_eq((word, names), (word, expected))
  }
}

///|
/// Each place knows what it takes, and answers with a call of its own.
test "a mistake is answered with the calls of its place" {
  for
    case in [
      // Unknown names.
      ("note(\"c4\").", "fsat(2)", ["fast"]),
      ("note(\"c4\").every(2, ", "fsat(2))", ["fast"]),
      ("note(\"c4\").every(2, rev().", "fsat(2))", ["fast"]),
      ("note(\"c4\").pan(sine.", "fsat(2))", ["fast"]),
      ("note(\"c4\").pan(sine.", "wobble(2))", ["range", "fast", "slow"]),
      (
        "song(section(\"a\", 1, s(\"bd\")), part(\"p\", \"a\")).",
        "again()",
        ["repeat"],
      ),
      ("", "nots(\"c4\")", ["note"]),
      ("s(\"bd\") + ", "silence", ["silence"]),
      // One letter means nothing, though descriptions are full of them.
      ("s(\"bd\") + ", "d", []),
      ("s(\"bd\") + ", "b", []),
      ("let Drums = s(\"bd\"); ", "drums", []),
      // Known names that are used wrongly.
      ("note(\"c4\").", "pan(-2)", ["pan"]),
      ("note(\"c4\").every(2, ", "pan(-2))", ["pan"]),
      ("note(\"c4\").every(2, ", ".rev())", ["every"]),
      ("note(\"c4\").jux(", "s(\"bd\"))", ["jux"]),
      ("note(\"c4\").pan(sine.range(1", "))", ["range"]),
      ("note(\"c4\").", "voiceLead()", ["voiceLead"]),
      ("s(\"bd\").room(0.5).fast(", ")", ["fast"]),
    ] {
    let (before, from, names) = case
    assert_eq(answer_to(before + from), (from, names))
  }
}
