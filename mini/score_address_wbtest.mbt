///|
fn loop_keys(text : String) -> (FixedArray[Int32], Array[String]) raise {
  let input = PlaybackInput::text(text)
  let writer : ScoreWriter = { words: FixedArray::make(4096, -1), used: 0, }
  writer.write_layout(input.resolve())
  guard input.lower() is Pattern(snapshot) else { fail("expected pattern") }
  let keys = snapshot.pat().entries().map(p => p.entry_key())
  assert_eq(writer.words[writer.words[15] + 1], keys.length())
  (writer.words, keys)
}

///|
fn strip_copy_prefix(key : String) -> StringView {
  if key.has_prefix("copy:") {
    match key.find("/") {
      Some(slash) => key[slash + 1:]
      None => key[:]
    }
  } else {
    key[:]
  }
}

///|
/// Check the entire cross-product, including unmatched and reordered members.
/// `compare_member_keys` compares authored `(address, ordinal)` keys; duplicate
/// occurrence pairing (`copy:N/`) is resolved in `compare_scores`.
fn check_key_edit(before : String, after : String) -> Unit raise {
  let (a, old) = loop_keys(before)
  let (b, new) = loop_keys(after)
  for i, x in old {
    let base_x = strip_copy_prefix(x)
    for j, y in new {
      let base_y = strip_copy_prefix(y)
      let left = a[a[15] + 2 + i] + 4
      let right = b[b[15] + 2 + j] + 4
      let cmp = compare_member_keys(a, left, b, right)
      assert_eq(
        cmp == 0,
        base_x == base_y,
        msg="\{before} -> \{after}: \{x}, \{y}",
      )
      assert_eq(cmp, -compare_member_keys(b, right, a, left))
    }
  }
}

///|
test "outer reference ordinal survives a change of definition and overlay order" {
  @qc.quick_check_fn_error(
    fn(pair : (Byte, Byte)) raise {
      let n = 1 + pair.0.to_int() % 5
      let m = 1 + pair.1.to_int() % 5
      let before = Array::make(n, "a").join(",")
      let after = Array::make(m, "a.rev()").join(",")
      check_key_edit(
        "let x=chord(\"C\");let a=stack(x,silence(),x);stack(\{before},s(\"bd\"))",
        "let a=stack(s(\"hh\"),chord(\"G7\"));stack(s(\"bd\"),\{after})",
      )
      true
    },
    max_success=35,
  )
}

///|
test "key equality follows authored addresses, not content, provenance or physical offsets" {
  for
    (a, b) in [
      ("note(\"60\")", "note(\"C4\")"),
      ("s(\"bd\").gain(\"0.5\")", "s(\"bd\").gain(\"0.50\")"),
      ("s(\"bd(0,4) bd\")", "s(\"~ bd\")"),
      ("stack(s(\"bd\"),s(\"bd\"))", "s(\"[bd hh](0,8),bd\")"),
      ("chord(\"C\").gain(0.5)", "chord(\"C\").slow(2)"),
      ("s(\"bd hh\")", "s(\"hh bd\")"),
      ("s(\"bd hh\")", "s(\"bd@2 hh\")"),
      ("s(\"bd hh\").gain(0.25)", "s(\"bd hh\").pan(sine)"),
      ("s(\"bd\").every(3,fast(2))", "s(\"bd\").every(3,fast(4))"),
      ("s(\"bd\").jux(rev())", "s(\"bd\").every(2,rev())"),
      ("s(\"ping\").slice(8,\"0 1\")", "s(\"ping\").slice(8,\"1 0\")"),
      ("let a=s(\"bd\");a", "let b=s(\"bd\");b"),
      (
        "let a=s(\"bd\");a.every(2,rev())", "let a=s(\"hh sd\");a.every(2,rev())",
      ),
    ] {
    check_key_edit(a, b)
    if !a.has_prefix("let ") {
      check_key_edit(a, "stack(note(\"77\"),\{a})")
    }
  }
}

///|
test "nested branch addresses charge one receiver and one back link per wrapper" {
  let mut text = "s(\"bd\")"
  let sizes = []
  for _ in 0..<9 {
    let writer : ScoreWriter = { words: FixedArray::make(512, -1), used: 0, }
    writer.write_layout(PlaybackInput::text(text).resolve())
    let words = writer.words
    let root = words[words[words[15] + 2] + 4]
    sizes.push(words[root])
    text += ".every(2,rev())"
  }
  // every:2 = arity, length, two words; rev: = arity, length, one word.
  for i in 1..<sizes.length() {
    assert_eq(sizes[i] - sizes[i - 1], 4 + 3 + 1)
  }
}
