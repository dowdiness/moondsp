///|
test "each operation is looked up by the number that a score has for it" {
  for code, operation in operations {
    if !(operation is Unknown) {
      assert_eq(operation.code(), code)
    }
  }
  // Those that no score has.
  @debug.assert_eq(
    [
      for code, operation in operations if operation is Unknown => code
    ],
    [1, 2, 6, 24],
  )
}
