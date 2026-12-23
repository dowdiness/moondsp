///|
fn sound_problem(
  source : String,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
) -> String {
  try @mini.parse(source, catalog~) catch {
    problem => problem.message()
  } noraise {
    _ => "accepted"
  }
}

///|
test "an unknown drum or sample name lists the sounds it could mean" {
  for
    case in [
      ("kick", "; did you mean 'bd' (kick drum)?"),
      ("snare", "; did you mean 'sd' (snare drum)?"),
      ("hihat", "; did you mean 'hh' (closed hi-hat) or 'oh' (open hi-hat)?"),
      ("hat", "; did you mean 'hh' (closed hi-hat) or 'oh' (open hi-hat)?"),
      (
        "piano", "; did you mean 'piano_c2', 'piano_c4', 'piano_c6', or 'upright_a4' (upright piano, A4)?",
      ),
      ("kalmiba", "; did you mean 'kalimba_cs5' or 'kalimba_g5'?"),
      ("piano_c5", "; did you mean 'piano_c2', 'piano_c4', or 'piano_c6'?"),
      ("BD", "; did you mean 'bd'?"),
      // Nothing is close, and every two-letter name is a typo of another.
      ("cowbell", ""),
      ("bx", ""),
      ("bass", "; 'bass' is an instrument, so write note(\"...\").s(\"bass\")"),
    ] {
    let (name, hint) = case
    assert_eq(
      sound_problem("s(\"\{name}\")"),
      "unknown drum or sample name '\{name}'\{hint}",
    )
  }
}

///|
test "an unknown instrument name lists instruments and samples, not drums" {
  for
    case in [
      ("bas", "; did you mean 'bass'?"),
      ("sawtoth", "; did you mean 'sawtooth'?"),
      ("mbira", "; did you mean 'mbira_e3', 'mbira_b4', or 'mbira_fs5'?"),
      ("kick", ""),
      ("bd", "; 'bd' is a drum, so write s(\"bd\")"),
    ] {
    let (name, hint) = case
    assert_eq(
      sound_problem("note(\"60\").s(\"\{name}\")"),
      "unknown instrument or sample name '\{name}'\{hint}",
    )
  }
}

///|
test "samples added by the host are named by their names alone" {
  let mut catalog = @sound.Catalog::standard()
  guard @mini.sample_root("A4") is Some(root) else { fail("A4 is a root") }
  for name in ["rain_1", "rain_2", "rain_3", "rain_4", "rain_5", "rain_6"] {
    catalog = catalog.add_sample(name, root~)
  }
  assert_eq(
    sound_problem("s(\"rain\")", catalog~),
    "unknown drum or sample name 'rain'; did you mean 'rain_1', 'rain_2', 'rain_3', 'rain_4', or 2 more?",
  )
  // Every added sample is described as a local recording with a MIDI root.
  for name in ["local", "recording", "midi"] {
    assert_eq(
      sound_problem("s(\"\{name}\")", catalog~),
      "unknown drum or sample name '\{name}'",
    )
  }
}

///|
test "the same name in another case is the one suggestion" {
  guard @mini.sample_root("A4") is Some(root) else { fail("A4 is a root") }
  let catalog = @sound.Catalog::standard().add_sample("PIANO", root~)
  assert_eq(
    sound_problem("s(\"piano\")", catalog~),
    "unknown drum or sample name 'piano'; did you mean 'PIANO'?",
  )
}

///|
test "names that differ only by case are capped like any other" {
  guard @mini.sample_root("A4") is Some(root) else { fail("A4 is a root") }
  let mut catalog = @sound.Catalog::standard()
  for name in ["RAIN", "Rain", "rAin", "raIn", "raiN"] {
    catalog = catalog.add_sample(name, root~)
  }
  assert_eq(
    sound_problem("s(\"rain\")", catalog~),
    "unknown drum or sample name 'rain'; did you mean 'RAIN', 'Rain', 'rAin', 'raIn', or 1 more?",
  )
}
