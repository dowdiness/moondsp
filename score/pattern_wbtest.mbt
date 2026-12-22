///|
test "PatternExpr hash_seed collision does not alias distinct values" {
  let saved = next_pattern_expr_hash_seed.val
  next_pattern_expr_hash_seed.val = 42
  let first = rest()
  next_pattern_expr_hash_seed.val = 42
  let second = sample("ping")
  next_pattern_expr_hash_seed.val = 42
  let third = rest()
  next_pattern_expr_hash_seed.val = saved
  assert_eq(first.expr().hash_seed, second.expr().hash_seed)
  assert_eq(first.expr().hash_seed, third.expr().hash_seed)
  assert_true(first.expr() != second.expr())
  assert_true(first.expr() != third.expr())
  let expr_memo : Map[PatternExpr, Int32] = Map([])
  expr_memo.set(first.expr(), 1)
  expr_memo.set(second.expr(), 2)
  expr_memo.set(third.expr(), 3)
  assert_eq(expr_memo.get(first.expr()), Some(1))
  assert_eq(expr_memo.get(second.expr()), Some(2))
  assert_eq(expr_memo.get(third.expr()), Some(3))
  let combined = sequence([first, second])
  let samples : Array[String] = []
  combined.expr().each_heard_sample(s => samples.push(s.name()))
  assert_eq(samples, ["ping"])
  let seen : Set[PatternExpr] = Set([])
  assert_true(seen.insert_and_check(first.expr()))
  assert_true(seen.insert_and_check(second.expr()))
  assert_false(seen.insert_and_check(first.expr()))
}

///|
priv suberror StopVisit {
  StopVisit(String)
}

///|
test "PatternExpr::each_heard_sample propagates errors raised by visit" {
  let phrase = sequence([sample("ping"), sample("ping")])
  let mut caught = ""
  phrase.expr().each_heard_sample(s => raise StopVisit(s.name())) catch {
    StopVisit(name) => caught = name
  }
  assert_eq(caught, "ping")
}
