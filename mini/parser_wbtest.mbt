///|
test "mini_comment_end handles block and line comment edge cases" {
  assert_eq(mini_comment_end("/**/", 0), Some(4))
  assert_eq(mini_comment_end("/***/", 0), Some(5))
  assert_eq(mini_comment_end("/*/", 0), None)
  assert_eq(mini_comment_end("/* a * b ** c */ rest", 0), Some(16))
  // Adjacent block comments must not greedily merge into one span.
  assert_eq(mini_comment_end("/* a */ /* b */", 0), Some(7))
  assert_eq(mini_comment_end("/* line1\nline2 */x", 0), Some(17))
  assert_eq(mini_comment_end("// line\nnext", 0), Some(7))
  assert_eq(mini_comment_end("/* 𝄞 */x", 0), Some(8))
  assert_eq(mini_comment_end("/* unclosed", 0), None)
  assert_eq(mini_comment_end("bd", 0), None)
  assert_eq(mini_comment_end("", 0), None)
}

///|
test "mini_opaque_end handles quotes and terminated or unterminated comments" {
  assert_eq(mini_opaque_end("\"bd\" rest", 0), Some(4))
  assert_eq(mini_opaque_end("\"unterminated", 0), Some(13))
  assert_eq(mini_opaque_end("/**/x", 0), Some(4))
  assert_eq(mini_opaque_end("/*/", 0), Some(3))
  assert_eq(mini_opaque_end("/* unclosed", 0), Some(11))
  assert_eq(mini_opaque_end("// line\nnext", 0), Some(7))
  assert_eq(mini_opaque_end("bd", 0), None)
  assert_eq(mini_opaque_end("", 0), None)
}

///|
test "Parser::skip_whitespace_saw_newline handles comments, newlines, and bounds" {
  let p1 = Parser("  /* a */ /* b */bd", catalog=@palette.Catalog::standard())
  assert_false(p1.skip_whitespace_saw_newline())
  assert_eq(p1.pos, 17)

  let p2 = Parser(
    "  /* line1\nline2 */ bd",
    catalog=@palette.Catalog::standard(),
  )
  assert_true(p2.skip_whitespace_saw_newline())
  assert_eq(p2.pos, 20)

  let p3 = Parser("  // comment\n  bd", catalog=@palette.Catalog::standard())
  assert_true(p3.skip_whitespace_saw_newline())
  assert_eq(p3.pos, 15)

  // Defensive check when pos is already past limit.
  let p4 = Parser("bd", catalog=@palette.Catalog::standard())
  p4.limit = 1
  p4.pos = 2
  assert_false(p4.skip_whitespace_saw_newline())
  assert_eq(p4.pos, 2)
}
