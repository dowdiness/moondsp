///|
fn sound_problem(
  source : String,
  catalog~ : @palette.Catalog = @palette.Catalog::standard(),
) -> String {
  try @mini.parse(source, catalog~) catch {
    problem => problem.message()
  } noraise {
    _ => "accepted"
  }
}

///|
test "an unknown name lists the sounds it could mean" {
  for
    case in [
      (
        "kick", "; did you mean 'bd' (kick drum) or 'boom' (long, deep kick that plays notes)?",
      ),
      ("snare", "; did you mean 'sd' (snare drum)?"),
      ("hihat", "; did you mean 'hh' (closed hi-hat) or 'oh' (open hi-hat)?"),
      ("hat", "; did you mean 'hh' (closed hi-hat) or 'oh' (open hi-hat)?"),
      (
        "piano", "; did you mean 'epiano' (electric piano), 'piano_c2', 'piano_c4', 'piano_c6', or 1 more?",
      ),
      ("kalmiba", "; did you mean 'kalimba_cs5' or 'kalimba_g5'?"),
      ("mbira", "; did you mean 'mbira_e3', 'mbira_b4', or 'mbira_fs5'?"),
      ("bas", "; did you mean 'bass'?"),
      ("piano_c5", "; did you mean 'piano_c2', 'piano_c4', or 'piano_c6'?"),
      ("BD", "; did you mean 'bd'?"),
      // Nothing is close, and every two-letter name is a typo of another.
      ("vibraslap", ""),
      ("bx", ""),
    ] {
    let (name, hint) = case
    assert_eq(
      sound_problem("s(\"\{name}\")"),
      "unknown sound name '\{name}'\{hint}",
    )
  }
}

///|
test "a voice is looked up among the same sounds" {
  for
    case in [
      ("sawtoth", "; did you mean 'sawtooth'?"),
      (
        "kick", "; did you mean 'bd' (kick drum) or 'boom' (long, deep kick that plays notes)?",
      ),
      ("vibraslap", ""),
    ] {
    let (name, hint) = case
    assert_eq(
      sound_problem("note(\"60\").s(\"\{name}\")"),
      "unknown sound name '\{name}'\{hint}",
    )
  }
}

///|
test "samples added by the host are named by their names alone" {
  let mut catalog = @palette.Catalog::standard()
  guard @pitch.RootPitch::parse("A4") is Some(root) else {
    fail("A4 is a root")
  }
  for name in ["rain_1", "rain_2", "rain_3", "rain_4", "rain_5", "rain_6"] {
    catalog = catalog.add_sample(name, root~)
  }
  assert_eq(
    sound_problem("s(\"rain\")", catalog~),
    "unknown sound name 'rain'; did you mean 'rain_1', 'rain_2', 'rain_3', 'rain_4', or 2 more?",
  )
  // What is said of every added sample does not tell them apart.
  for name in ["recorded"] {
    assert_eq(
      sound_problem("s(\"\{name}\")", catalog~),
      "unknown sound name '\{name}'",
    )
  }
}

///|
test "the same name in another case is the one suggestion" {
  guard @pitch.RootPitch::parse("A4") is Some(root) else {
    fail("A4 is a root")
  }
  let catalog = @palette.Catalog::standard().add_sample("PIANO", root~)
  assert_eq(
    sound_problem("s(\"piano\")", catalog~),
    "unknown sound name 'piano'; did you mean 'PIANO'?",
  )
}

///|
test "names that differ only by case are capped like any other" {
  guard @pitch.RootPitch::parse("A4") is Some(root) else {
    fail("A4 is a root")
  }
  let mut catalog = @palette.Catalog::standard()
  for name in ["RAIN", "Rain", "rAin", "raIn", "raiN"] {
    catalog = catalog.add_sample(name, root~)
  }
  assert_eq(
    sound_problem("s(\"rain\")", catalog~),
    "unknown sound name 'rain'; did you mean 'RAIN', 'Rain', 'rAin', 'raIn', or 1 more?",
  )
}
