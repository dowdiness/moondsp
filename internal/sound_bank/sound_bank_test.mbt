///|
test "check_past accepts totals up to MAX_PAST and rejects sums above it" {
  assert_eq(
    @sound_bank.check_past(0.0, "echo", @graph.MAX_PAST),
    Ok(@graph.MAX_PAST),
  )
  match @sound_bank.check_past(@graph.MAX_PAST, "echo", 1.0) {
    Ok(_) => fail("expected check_past to reject sum exceeding MAX_PAST")
    Err(why) => {
      assert_true(why.contains("echo"))
      assert_true(why.contains("\{@graph.MAX_PAST}"))
    }
  }
}
