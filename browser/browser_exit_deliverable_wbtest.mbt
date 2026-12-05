///|
fn exit_block(set : () -> Bool) -> Array[Double] raise {
  reset_phase()
  assert_true(init_exit_deliverable_graph(48000.0, 4))
  assert_true(set())
  assert_true(process_exit_deliverable_block(48000.0, 4))
  [
    for index in 0..<4 => exit_deliverable_output_sample(index)
  ]
}

///|
test "exit deliverable setters refuse before initialization" {
  reset_phase()
  assert_false(set_exit_deliverable_lfo_rate(2.0))
  @debug.assert_eq(get_browser_error_code(), BROWSER_ERROR_NOT_INITIALIZED)
  assert_false(set_exit_deliverable_cutoff(800.0))
  @debug.assert_eq(get_browser_error_code(), BROWSER_ERROR_NOT_INITIALIZED)
  assert_false(set_exit_deliverable_gain(0.3))
  @debug.assert_eq(get_browser_error_code(), BROWSER_ERROR_NOT_INITIALIZED)
}

///|
test "exit deliverable cutoff setter refuses what the filter refuses and keeps processing" {
  reset_phase()
  assert_true(init_exit_deliverable_graph(48000.0, 4))
  for cutoff in [0.0, -1.0, 24000.0, 0.0 / 0.0, 1.0 / 0.0] {
    assert_false(set_exit_deliverable_cutoff(cutoff))
    @debug.assert_eq(get_browser_error_code(), BROWSER_ERROR_RUNTIME_CONTROL)
    assert_true(get_browser_last_error().contains("exit_deliverable.cutoff"))
    assert_true(process_exit_deliverable_block(48000.0, 4))
  }
  assert_true(set_exit_deliverable_cutoff(23999.0))
  @debug.assert_eq(get_browser_error_code(), BROWSER_ERROR_NONE)
}

///|
test "exit deliverable gain and lfo rate setters take every finite value" {
  reset_phase()
  assert_true(init_exit_deliverable_graph(48000.0, 4))
  for value in [-0.5, 0.0, 4.0] {
    assert_true(set_exit_deliverable_gain(value))
    assert_true(set_exit_deliverable_lfo_rate(value))
    assert_true(process_exit_deliverable_block(48000.0, 4))
  }
  for value in [0.0 / 0.0, 1.0 / 0.0, -1.0 / 0.0] {
    assert_false(set_exit_deliverable_gain(value))
    assert_true(get_browser_last_error().contains("exit_deliverable.gain"))
    assert_false(set_exit_deliverable_lfo_rate(value))
    assert_true(get_browser_last_error().contains("exit_deliverable.lfo"))
    assert_true(process_exit_deliverable_block(48000.0, 4))
  }
}

///|
test "exit deliverable setters reach the graph" {
  let default = exit_block(() => true)
  assert_true(exit_block(() => set_exit_deliverable_cutoff(200.0)) != default)
  assert_true(exit_block(() => set_exit_deliverable_gain(-0.3)) != default)
  assert_true(exit_block(() => set_exit_deliverable_lfo_rate(40.0)) != default)
}
