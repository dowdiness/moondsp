///|
fn feedback_block_after(rejected : Bool) -> Array[Double] raise {
  reset_phase()
  assert_true(process_compiled_block(440.0, 0.3, 48000.0, 4))
  if rejected {
    assert_false(process_compiled_block(880.0, 0.0 / 0.0, 48000.0, 4))
  }
  compiled_graph.val.unwrap().graph.process(compiled_context.val.unwrap())
  [
    for index in 0..<4 => compiled_output_sample(index)
  ]
}

///|
test "a block whose gain the graph refuses leaves its constant unchanged" {
  @debug.assert_eq(feedback_block_after(true), feedback_block_after(false))
}
