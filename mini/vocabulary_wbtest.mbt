///|
/// `cli/check` plays them.
test "the example of every call uses the call" {
  let calls = vocabulary().calls
  assert_true(calls.length() > 50)
  for call in calls {
    guard call.example is Some(example) else {
      fail("no example: \{call.name}")
    }
    let written = if call.position is (AfterSong | AfterPattern | AfterSignal) {
      ".\{call.name}("
    } else {
      "\{call.name}("
    }
    assert_true(example.contains(written), msg="\{written} in \{example}")
  }
}

///|
test "every mark is read inside the quotes" {
  for mark in notation_marks() {
    let call = if mark.name.has_prefix("{") { "chord" } else { "s" }
    let score = "\{call}(\"\{mark.name}\")"
    assert_eq(Draft(score).state().diagnostic(), None, msg=score)
  }
}

///|
test "a description gives the range that its control has" {
  let description = (name : String) => {
    vocabulary().calls
    .iter()
    .find_first(call => call.name == name && call.position is AfterPattern)
    .unwrap().description
  }
  assert_true(description("room").has_suffix(", from 0 to 1"))
  assert_true(description("pan").has_suffix(", from -1 to 1"))
  assert_true(description("gate").has_suffix(", from 0 to 1"))
  assert_true(description("gain").has_suffix(", from 0 up"))
  assert_true(description("speed").has_suffix("(reverse, rate)"))
}
