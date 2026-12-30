///|
fn loop_keys(
  text : String,
) -> (@layout.ScoreImage, Array[@layout.MemberKey]) raise {
  let input = PlaybackInput::text(text)
  let writer : ScoreWriter = { words: FixedArray::make(4096, -1), used: 0, }
  writer.write_layout(input.resolve())
  let image = writer.image()
  (image, member_rows(image).map(row => row.key()))
}

///|
/// Check reflexivity, antisymmetry, and sorted-table order of
/// `compare_member_keys` across all members of `before` and `after`.
fn check_key_edit(before : String, after : String) -> Unit raise {
  let (a, old) = loop_keys(before)
  let (b, new) = loop_keys(after)
  for i, left in old {
    assert_eq(compare_member_keys(a, left, a, left), 0)
    for j, right in new {
      assert_eq(
        compare_member_keys(a, left, b, right),
        -compare_member_keys(b, right, a, left),
        msg="\{before} -> \{after}: [\{i}] vs [\{j}]",
      )
    }
  }
  for right in new {
    assert_eq(compare_member_keys(b, right, b, right), 0)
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
      let left_src = "let x=chord(\"C\");let a=stack(x,silence(),x);stack(\{before},s(\"bd\"))"
      let right_src = "let a=stack(s(\"hh\"),chord(\"G7\"));stack(s(\"bd\"),\{after})"
      check_key_edit(left_src, right_src)
      let (a, old) = loop_keys(left_src)
      let (b, new) = loop_keys(right_src)
      // `s("bd")` is the last member in `before` and the first member in `after`.
      let bd = old[old.length() - 1]
      assert_eq(compare_member_keys(a, bd, b, new[0]), 0)
      true
    },
    max_success=35,
  )
}

///|
test "key equality follows authored addresses, not content, provenance or physical offsets" {
  for
    (a, b, same_first) in [
      ("note(\"60\")", "note(\"C4\")", true),
      ("s(\"bd\").gain(\"0.5\")", "s(\"bd\").gain(\"0.50\")", true),
      ("s(\"bd(0,4) bd\")", "s(\"~ bd\")", true),
      ("stack(s(\"bd\"),s(\"bd\"))", "s(\"[bd hh](0,8),bd\")", true),
      ("chord(\"C\").gain(0.5)", "chord(\"C\").slow(2)", true),
      ("s(\"bd hh\")", "s(\"hh bd\")", false),
      ("s(\"bd hh\")", "s(\"bd@2 hh\")", false),
      ("s(\"bd hh\").gain(0.25)", "s(\"bd hh\").pan(sine)", true),
      ("s(\"bd\").every(3,fast(2))", "s(\"bd\").every(3,fast(4))", false),
      ("s(\"bd\").jux(rev())", "s(\"bd\").every(2,rev())", false),
      ("s(\"ping\").slice(8,\"0 1\")", "s(\"ping\").slice(8,\"1 0\")", false),
      ("let a=s(\"bd\");a", "let b=s(\"bd\");b", false),
      (
        "let a=s(\"bd\");a.every(2,rev())", "let a=s(\"hh sd\");a.every(2,rev())",
        true,
      ),
    ] {
    check_key_edit(a, b)
    let (image_a, keys_a) = loop_keys(a)
    let (image_b, keys_b) = loop_keys(b)
    let cmp = compare_member_keys(image_a, keys_a[0], image_b, keys_b[0])
    assert_eq(cmp == 0, same_first, msg="\{a} vs \{b}")
    if !a.has_prefix("let ") {
      let wrapped = "stack(note(\"77\"),\{a})"
      check_key_edit(a, wrapped)
      let (image, keys) = loop_keys(wrapped)
      assert_eq(keys.length(), keys_a.length() + 1)
      for i, key in keys_a {
        assert_eq(
          compare_member_keys(image_a, key, image, keys[i + 1]),
          0,
          msg="\{a} wrapped at \{i}",
        )
      }
    }
  }
}

///|
test "nested branch addresses charge one receiver and one back link per wrapper" {
  let mut text = "s(\"bd\")"
  let sizes = []
  for _ in 0..<9 {
    let (image, keys) = loop_keys(text)
    sizes.push(keys[0].address(image).size(image))
    text += ".every(2,rev())"
  }
  // every:2 = arity, length, two words; rev: = arity, length, one word.
  for i in 1..<sizes.length() {
    assert_eq(sizes[i] - sizes[i - 1], 4 + 3 + 1)
  }
}
