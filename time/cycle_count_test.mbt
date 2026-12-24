///|
test "a cycle count refuses nonpositive values and preserves exact whole cycles" {
  for count in [-1, 0] {
    try @time.CycleCount(count) catch {
      @time.NonPositiveCycleCount => ()
    } noraise {
      _ => fail("accepted cycle count \{count}")
    }
  }
  let longest = @time.CycleCount(2147483647)
  assert_eq(longest.to_rational(), @time.Rational::from_int64(2147483647L))
}
