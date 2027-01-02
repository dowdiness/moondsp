///|
test "damaged turns keep the words read before the damage" {
  let words = (content : String) => {
    match NotationSyntax::read(content, pitches(), at=0) {
      Parsed(_) => fail("read: \{content}")
      Damaged(complete_words~, ..) =>
        complete_words.map(span => content[span.start:span.end].to_owned())
    }
  }
  // The last word of a closed group ends at its `>`.
  assert_eq(words("<60 61> <62 63"), ["60", "61", "62", "63"])
  assert_eq(words("<60 61]"), ["60", "61"])
}

///|
test "turns nested too deep are refused, by the score's limits or the reader's" {
  let problem = (levels : Int32) => {
    let notation = "<60 ".repeat(levels) + "61" + ">".repeat(levels)
    try PlaybackInput::text("note(\"\{notation}\")").reader() catch {
      problem => Some(problem)
    } noraise {
      _ => None
    }
  }
  assert_true(problem(5) is None)
  assert_true(problem(127) is Some(OverLimit(_)))
  assert_true(problem(129) is Some(OverLimit(Song(Nesting(limit=128)))))
}
