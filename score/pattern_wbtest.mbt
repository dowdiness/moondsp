///|
test "PatternExpr and PatternNode hash_seed collision does not alias distinct values" {
  let saved = next_pattern_expr_hash_seed.val
  next_pattern_expr_hash_seed.val = 42
  let first = rest()
  next_pattern_expr_hash_seed.val = 42
  let second = sample("ping")
  next_pattern_expr_hash_seed.val = 42
  let third = rest()
  next_pattern_expr_hash_seed.val = saved
  assert_eq(first.node().expr.hash_seed, second.node().expr.hash_seed)
  assert_eq(first.node().expr.hash_seed, third.node().expr.hash_seed)
  assert_true(first.node().expr != second.node().expr)
  assert_true(first.node().expr != third.node().expr)
  assert_true(first.node() != second.node())
  let expr_memo : Map[PatternExpr, Int32] = Map([])
  expr_memo.set(first.node().expr, 1)
  expr_memo.set(second.node().expr, 2)
  expr_memo.set(third.node().expr, 3)
  assert_eq(expr_memo.get(first.node().expr), Some(1))
  assert_eq(expr_memo.get(second.node().expr), Some(2))
  assert_eq(expr_memo.get(third.node().expr), Some(3))
  let combined = sequence([first, second])
  let samples : Array[String] = []
  combined.node().each_heard_sample(s => samples.push(s.name()))
  assert_eq(samples, ["ping"])
  let seen : Set[PatternNode] = Set([])
  assert_true(seen.insert_and_check(first.node()))
  assert_true(seen.insert_and_check(second.node()))
  assert_false(seen.insert_and_check(first.node()))
}
