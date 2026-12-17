///|
test "render selects a single ending, with no implicit extra time" {
  for
    (args, expected) in (
      [
        ([], Cut),
        (["--out", "sample.wav"], Cut),
        (["--tail", "0"], LetRing(Seconds(0))),
        (["--tail=0.25"], LetRing(Seconds(0.25))),
        (["--play-on=0"], KeepPlaying(Seconds(0))),
        (["--play-on", "3600"], KeepPlaying(Seconds(3600))),
      ] : Array[(Array[String], @offline.Ending)]) {
    let argv = ["render", ..args, "-"]
    guard root_command().parse_outcome(argv~) is Parsed(matches) &&
      matches.subcommand is Some(("render", options)) else {
      fail("expected a render command")
    }
    assert_eq(parse_ending(options), expected)
  }
}

///|
test "render rejects conflicting or repeated endings even for zero seconds" {
  for
    args in [
      ["--tail", "0", "--play-on", "0"],
      ["--play-on=0", "--tail=0"],
      ["--tail=1", "--tail=2"],
      ["--play-on=2", "--play-on=1"],
    ] {
    let argv = ["render", ..args, "-"]
    assert_true(root_command().parse_outcome(argv~) is Failed(_))
  }
}

///|
test "both ending flags require finite seconds in range" {
  for flag in ["--tail", "--play-on"] {
    for text in ["-0.001", "3600.1", "inf", "NaN", "1e999", "oops"] {
      let argv = ["render", "\{flag}=\{text}", "-"]
      guard root_command().parse_outcome(argv~) is Parsed(matches) &&
        matches.subcommand is Some(("render", options)) else {
        fail("expected a duration to validate")
      }
      try parse_ending(options) catch {
        UsageError(message) => assert_true(message.contains(flag))
      } noraise {
        _ => fail("accepted \{flag}=\{text}")
      }
    }
  }
}
