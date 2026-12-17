///|
test "invalid render lengths are rejected at construction" {
  try Cycles(0) catch {
    NotPositive => ()
  } noraise {
    _ => fail("expected zero cycles to be rejected")
  }
  for n in [1, 2, 2147483647] {
    assert_eq(Cycles(n).count(), n)
  }
}
