///|
test "browser graph error code values stay ABI compatible" {
  @debug.assert_eq(BROWSER_ERROR_NONE, 0)
  @debug.assert_eq(BROWSER_ERROR_NOT_INITIALIZED, 1)
  @debug.assert_eq(BROWSER_ERROR_COMPILE_REJECTED, 2)
  @debug.assert_eq(BROWSER_ERROR_HOT_SWAP_QUEUE, 3)
  @debug.assert_eq(BROWSER_ERROR_TOPOLOGY_QUEUE, 4)
  @debug.assert_eq(BROWSER_ERROR_RUNTIME_CONTROL, 5)
  @debug.assert_eq(BROWSER_ERROR_INIT, 6)
}

///|
test "browser error reports queue before initialization" {
  reset_phase()

  assert_false(queue_compiled_hot_swap())

  let message = get_browser_last_error()
  @debug.assert_eq(get_browser_error_code(), BROWSER_ERROR_NOT_INITIALIZED)
  assert_true(message.contains("compiled_hot_swap.queue"))
  assert_true(message.contains("graph not initialized"))
  @debug.assert_eq(get_browser_error_length(), message.length())
  @debug.assert_eq(get_browser_error_char(0), message[0].to_int())
  @debug.assert_eq(get_browser_error_char(-1), 0)
  @debug.assert_eq(get_browser_error_char(message.length()), 0)
}

///|
test "browser error reports compiled runtime control failure" {
  reset_phase()
  assert_true(init_compiled_graph(48000.0, 4))

  assert_false(process_compiled_block(0.0 / 0.0, 0.3, 48000.0, 4))

  let message = get_browser_last_error()
  @debug.assert_eq(get_browser_error_code(), BROWSER_ERROR_RUNTIME_CONTROL)
  assert_true(message.contains("compiled.process"))
  assert_true(message.contains("InvalidParamValue"))
}

///|
test "browser error reports invalid topology queue state" {
  reset_phase()
  assert_true(init_compiled_topology_edit_graph(48000.0, 4))

  assert_false(queue_compiled_topology_delete_edit())

  let message = get_browser_last_error()
  @debug.assert_eq(get_browser_error_code(), BROWSER_ERROR_TOPOLOGY_QUEUE)
  assert_true(message.contains("compiled_topology_delete.queue"))
  assert_true(message.contains("no inserted node to delete"))
}

///|
test "the stereo feedback loop refuses a loop gain it cannot keep stable" {
  reset_phase()
  assert_true(init_compiled_stereo_graph(48000.0, 4))
  for gain in [-0.01, 0.96, 1.0, 0.0 / 0.0, 1.0 / 0.0] {
    assert_false(
      process_compiled_stereo_block(440.0, gain, 0.0, 0.0, 1000.0, 48000.0, 4),
    )
    @debug.assert_eq(get_browser_error_code(), BROWSER_ERROR_RUNTIME_CONTROL)
    assert_true(get_browser_last_error().contains("compiled_stereo.process"))
  }
  for gain in [0.0, 0.5, 0.95] {
    assert_true(
      process_compiled_stereo_block(440.0, gain, 0.0, 0.0, 1000.0, 48000.0, 4),
    )
  }
}

///|
test "browser init reports why the context could not be built" {
  reset_phase()

  assert_false(init_compiled_graph(48000.0, 0))
  @debug.assert_eq(get_browser_error_code(), BROWSER_ERROR_INIT)
  assert_true(get_browser_last_error().contains("compiled.init"))
  assert_true(get_browser_last_error().contains("block size 0"))

  for rate in [0.0 / 0.0, 0.0] {
    assert_false(init_compiled_graph(rate, 4))
    @debug.assert_eq(get_browser_error_code(), BROWSER_ERROR_INIT)
    assert_true(get_browser_last_error().contains("sample rate"))
    assert_false(get_browser_last_error().contains("block size"))
  }

  assert_true(init_compiled_graph(48000.0, 4))
  @debug.assert_eq(compiled.failure(), None)
  @debug.assert_eq(get_browser_error_code(), BROWSER_ERROR_NONE)

  assert_false(init_compiled_graph(48000.0, -1))
  assert_true(get_browser_last_error().contains("block size -1"))
}

///|
test "browser demo parses sample rate once at init_demo" {
  demo.val = None
  @debug.assert_eq(tick(freq_hz=440.0), 0.0)
  @debug.assert_eq(tick_source(source_id=4, freq_hz=440.0), 0.0)

  for rate in [0.0 / 0.0, 0.0, -48000.0] {
    assert_false(init_demo(rate))
    @debug.assert_eq(get_browser_error_code(), BROWSER_ERROR_INIT)
    assert_true(get_browser_last_error().contains("demo.init"))
    assert_true(get_browser_last_error().contains("sample rate"))
    @debug.assert_eq(tick(freq_hz=440.0), 0.0)
  }

  assert_true(init_demo(48000.0))
  @debug.assert_eq(get_browser_error_code(), BROWSER_ERROR_NONE)
  let first = tick(freq_hz=440.0)
  let second = tick(freq_hz=440.0)
  @debug.assert_eq(first, 0.0)
  assert_true(second != first)

  reset_phase()
  @debug.assert_eq(tick(freq_hz=440.0), first)
  @debug.assert_eq(tick(freq_hz=0.0 / 0.0), 0.0)
  @debug.assert_eq(tick(freq_hz=440.0), second)

  assert_false(init_demo(0.0))
  @debug.assert_eq(tick(freq_hz=440.0), 0.0)
}
