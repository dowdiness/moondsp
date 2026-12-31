///|
fn feedback_block_after(rejected : Bool) -> Array[Double] raise {
  proof_reset()
  assert_true(proof_init(0, 48000.0, 4))
  assert_true(proof_process(440.0, 0.3, 0.0, 0.0, 1800.0))
  if rejected {
    assert_false(proof_process(880.0, 0.0 / 0.0, 0.0, 0.0, 1800.0))
  }
  guard proof_host.active is MonoFeedback(proof) else {
    fail("expected MonoFeedback")
  }
  proof.graph.process()
  [
    for index in 0..<4 => proof_left_sample(index)
  ]
}

///|
test "a block whose gain the graph refuses leaves its constant unchanged" {
  @debug.assert_eq(feedback_block_after(true), feedback_block_after(false))
}
