///|
/// Each source plays; inspection through `ScoreReader` must return what the player
/// returns.
fn check_programs(sources : Array[String]) -> Unit raise {
  let mut wrong = ""
  for source in sources {
    ignore(check_program(source)) catch {
      _ => wrong = wrong + "\n" + source
    }
  }
  guard wrong == "" else { fail("inspection differs from playback:\{wrong}") }
}

///|
test "S1 a voice or degrade over ply is decided per repeat inside a slice body" {
  check_programs([
    "s(\"bd\").ply(2).s(\"bd sd\").slice(2, \"0 1\")", "s(\"bd\").ply(2).degradeBy(0.4).slice(2, \"0 1\")",
    "s(\"bd\").every(2, ply(2)).degradeBy(0.4).slice(2, \"0 1\")", "note(\"C4\").jux(ply(2)).s(\"bass pad\").slice(2, \"0 1\")",
    "s(\"bd\").rev().ply(2).s(\"bd sd\").slice(2, \"0 1\")", "s(\"bd\").ply(2).rev().ply(2).s(\"bd sd\").slice(2, \"0 1\")",
  ])
}

///|
test "S2 a voice or degrade over an inner slice is decided per inner slice" {
  check_programs([
    "s(\"ping\").slice(4, \"0 1\").s(\"bass pad\").slice(2, \"0 1\")", "note(\"C4\").slice(2, \"0 1\").degradeBy(0.4).slice(2, \"0 1\")",
    "note(\"C4*3\").slice(2, \"0 1\").s(\"bass pad\").slice(2, \"0 1\")",
  ])
}

///|
test "S3 a later repeat of a slice keeps control values of its scrambled body" {
  check_programs([
    "note(\"C4\").gain(\"0.5 0.8\").scramble(4).slice(4, \"0\").ply(2)", "note(\"C4\").pan(sine).scramble(4).slice(4, \"0\")",
  ])
}

///|
test "S4 body controls under rev, iter, every, and nested slice match playback" {
  check_programs([
    "note(\"C4\").gain(\"0.5 0.8\").rev().slice(2, \"0\").ply(2)", "note(\"C4\").gain(\"0.5 0.8\").iter(2).slice(2, \"0\").slow(2)",
    "note(\"C4\").every(2, gain(0.5)).slice(2, \"0\").slow(2)", "note(\"C4\").pan(saw).scramble(4).fast(2).slice(4, \"0\").ply(2)",
    "note(\"C4\").pan(saw).fast(2).scramble(4).slice(4, \"0\").ply(2)", "note(\"C4\").gain(\"0.5 0.8\").slice(4, \"0 1\").scramble(4).slice(2, \"0 1\").ply(2)",
    "note(\"C4\").gain(\"0.5 0.8\").slice(4, \"0 1\").rev().slice(2, \"0 1\").ply(2)",
  ])
}

///|
test "S5 struct over slice and ply preserves begin/end and control precedence" {
  check_programs([
    "s(\"piano_c4\").slice(4, \"0 1 2 3\").struct(\"t*4\")", "s(\"piano_c4\").begin(0.1).slice(4, \"0 1 2 3\").struct(\"t ~ t -\")",
    "s(\"piano_c4\").slice(4, \"0 1 2 3\").begin(0.5).struct(\"t*4\")", "s(\"piano_c4\").slice(4, \"0 1 2 3\").struct(\"t*4\").ply(2)",
    "note(\"C4 E4 G4\").struct(\"t ~ t -\").ply(2)", "note(\"C4 E4 G4\").ply(2).struct(\"t ~ t -\")",
    "chord(\"C Am\").slow(2).struct(\"t - - t - - t -\").ply(2)", "note(\"C4 E4 G4\").struct(\"t(3,8)\").rev().ply(2)",
  ])
}
