///|
/// The call stack of a browser is small. These go as deep as their limits allow, or a
/// little deeper, and must be refused or read, and not overflow it.
test "the deepest texts that are read do not fill the stack" {
  let names = (count : Int32, next : String) => {
    Array::makei(count, i => {
      "let a\{i + 1} = \{next.replace_all(old="@", new="a\{i}")}; "
    }).join("")
  }
  let texts = [
    "let a0 = note(\"60\").lpf(1000); \{names(240, "cat(@)")}a240.fast(2)",
    "let a0 = note(\"60\"); \{names(250, "@.rev()")}a250.fast(2)",
    "let a0 = note(\"60\"); \{names(509, "@")}a509",
    "note(\"\{"[".repeat(126)}60\{"]".repeat(126)}\")",
    "note(\"60\").every(2, \{"every(2, ".repeat(100)}rev()\{")".repeat(100)})",
    "\{"(".repeat(126)}note(\"60\")\{")".repeat(126)}",
  ]
  for text in texts {
    assert_true(
      Draft(text).check_playback_within(block_window())
      is (Ok(_) | Err({ problem: OverLimit(_), .. })),
      msg=text[:60].to_owned(),
    )
    let played = Ok(finish_score(PlaybackInput::text(text))) catch {
      error => Err(error)
    }
    assert_true(played is (Ok(_) | Err(OverLimit(_))), msg=text[:60].to_owned())
  }
}

///|
test "the deepest pattern of the library is written without filling the stack" {
  let mut pattern = @score.note(60.0)
  for depth in 1..<2000 {
    pattern = pattern.reverse()
    guard depth is (254 | 300 | 500 | 1999) else { continue }
    let written = Ok(
      @song.from_pattern(pattern, catalog=@palette.Catalog::standard()),
    ) catch {
      error => Err(error)
    }
    assert_eq(written is Ok(_), depth == 254)
    assert_true(written is (Ok(_) | Err(OverLimit(Nesting(..)))))
  }
}
