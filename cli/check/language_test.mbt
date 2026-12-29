///|
/// The help and refusals print them for the author to copy.
test "a player accepts the example of every call" {
  let examples : Set[String] = Set([])
  for call in @mini.vocabulary().calls {
    guard call.example is Some(example) else { fail(call.name) }
    examples.insert(example)
  }
  for example in examples {
    let verdict = live(example)
    guard verdict is Accepted({ warnings: [], .. }) else {
      fail("\{example}\n\{report(verdict, "-")}")
    }
  }
}

///|
test "the language is listed with every call and signal" {
  let text = @check.language_lines().join("\n")
  let { calls, signals, .. } = @mini.vocabulary()
  for call in calls {
    // What `f` takes is what follows a pattern.
    if !(call.position is Callback) {
      assert_true(text.contains(call.description), msg=call.name)
    }
  }
  for signal in signals {
    assert_true(text.contains(signal.description), msg=signal.name)
  }
}
