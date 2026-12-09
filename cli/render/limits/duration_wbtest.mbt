///|
test "invalid render lengths are rejected at construction" {
  try Cycles(0) catch {
    NotPositive => ()
  } noraise {
    _ => fail("expected zero cycles to be rejected")
  }
  for seconds in [-1.0 / RATE.to_double(), 3600.001, 0.0 / 0.0] {
    try Tail(seconds) catch {
      TailOutOfRange => ()
    } noraise {
      _ => fail("expected an invalid tail to be rejected")
    }
  }
  assert_eq(Tail(0.0).frames(), 0L)
  assert_eq(Tail(3600.0).frames(), 3600L * RATE.to_int64())
}
