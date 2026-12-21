///|
test "PatternNode hash_seed collision does not alias distinct nodes" {
  let saved = next_pattern_node_hash_seed.val
  next_pattern_node_hash_seed.val = 42
  let first = rest()
  next_pattern_node_hash_seed.val = 42
  let second = sample("ping")
  next_pattern_node_hash_seed.val = saved
  assert_eq(first.node().hash_seed, second.node().hash_seed)
  assert_true(first.node() != second.node())
  let combined = sequence([first, second])
  let samples : Array[String] = []
  combined.node().each_heard_sample(s => samples.push(s.name()))
  assert_eq(samples, ["ping"])
  let seen : Set[PatternNode] = Set([])
  assert_true(seen.insert_and_check(first.node()))
  assert_true(seen.insert_and_check(second.node()))
  assert_false(seen.insert_and_check(first.node()))
}
