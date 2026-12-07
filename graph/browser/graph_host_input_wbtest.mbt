///|
fn reset_graph_host_for_test() -> Unit {
  if graph_host_engine.val is Some(engine) {
    engine.close()
  }
  graph_host_engine.val = None
  graph_host_context.val = None
  graph_host_handles.clear()
  graph_host_next_handle.val = 1
  graph_host_pending.clear()
  graph_host_bindings.val = ""
  graph_host_clear_input()
}

///|
fn push_ascii(text : String) -> Unit {
  for i in 0..<text.length() {
    graph_host_push_char(text[i].to_int())
  }
}

///|
const MINIMAL_VALID_GRAPH_JSON : String = "{\"nodes\":[{\"type\":\"oscillator\",\"waveform\":\"sine\",\"frequency\":440},{\"type\":\"output\",\"input\":0}]}"

///|
test "graph_host_process rejects with InvalidState when engine is uninitialized" {
  reset_graph_host_for_test()
  // Seed a stale error to verify uninitialized process overwrites error state.
  let _ = graph_host_reject(InvalidGraph, "stale error", node_index=Some(3))
  assert_false(graph_host_process(GRAPH_HOST_BLOCK_SIZE))
  assert_eq(graph_host_error_code(), 1)
  assert_eq(graph_host_error.val, "Engine not initialized")
  assert_eq(graph_host_error_node_index(), -1)
  reset_graph_host_for_test()
}

///|
test "graph_host_push_char poisons input on invalid Unicode scalar values" {
  reset_graph_host_for_test()
  assert_true(graph_host_init(48000.0))
  let invalid_scalars : Array[Int32] = [-1, 0xD800, 0xDFFF, 0x110000]
  for bad in invalid_scalars {
    graph_host_clear_input()
    assert_false(graph_host_input_poisoned.val)
    push_ascii(MINIMAL_VALID_GRAPH_JSON)
    graph_host_push_char(bad)
    assert_true(graph_host_input_poisoned.val)
    assert_eq(graph_host_mount(), 0)
    assert_eq(graph_host_error_code(), 8)
    assert_eq(graph_host_error_node_index(), -1)
    assert_true(graph_host_error_length() > 0)
    // Mounting clears the poisoned state so a subsequent valid mount succeeds.
    assert_false(graph_host_input_poisoned.val)
    assert_eq(graph_host_input_length.val, 0)
  }
  push_ascii(MINIMAL_VALID_GRAPH_JSON)
  let handle = graph_host_mount()
  assert_true(handle > 0)
  reset_graph_host_for_test()
}

///|
test "graph_host_push_char bounds input length and rejects overflow at mount" {
  reset_graph_host_for_test()
  assert_true(graph_host_init(48000.0))
  graph_host_clear_input()
  for _ in 0..<MAX_GRAPH_HOST_INPUT_CODE_UNITS {
    graph_host_push_char(0x20)
  }
  assert_false(graph_host_input_poisoned.val)
  assert_eq(graph_host_input_length.val, MAX_GRAPH_HOST_INPUT_CODE_UNITS)
  // One extra code unit exceeds the limit and poisons the input without growing it.
  graph_host_push_char(0x20)
  assert_true(graph_host_input_poisoned.val)
  assert_eq(graph_host_input_length.val, MAX_GRAPH_HOST_INPUT_CODE_UNITS)
  // Additional valid characters while poisoned do not grow the buffer.
  graph_host_push_char(0x41)
  assert_eq(graph_host_input_length.val, MAX_GRAPH_HOST_INPUT_CODE_UNITS)
  assert_eq(graph_host_mount(), 0)
  assert_eq(graph_host_error_code(), 8)
  assert_eq(graph_host_error_node_index(), -1)
  assert_true(graph_host_error_length() > 0)
  assert_false(graph_host_input_poisoned.val)
  assert_eq(graph_host_input_length.val, 0)
  // Supplementary scalar (2 UTF-16 code units) with only 1 unit remaining also overflows.
  graph_host_clear_input()
  graph_host_input_length.val = MAX_GRAPH_HOST_INPUT_CODE_UNITS - 1
  graph_host_push_char(0x1F600)
  assert_true(graph_host_input_poisoned.val)
  assert_eq(graph_host_input_length.val, MAX_GRAPH_HOST_INPUT_CODE_UNITS - 1)
  assert_eq(graph_host_mount(), 0)
  assert_eq(graph_host_error_code(), 8)
  assert_false(graph_host_input_poisoned.val)
  reset_graph_host_for_test()
}

///|
test "graph_host_clear_input and graph_host_close reset poisoned state" {
  reset_graph_host_for_test()
  assert_true(graph_host_init(48000.0))
  graph_host_push_char(-1)
  assert_true(graph_host_input_poisoned.val)
  graph_host_clear_input()
  assert_false(graph_host_input_poisoned.val)
  assert_eq(graph_host_input_length.val, 0)
  push_ascii(MINIMAL_VALID_GRAPH_JSON)
  let handle = graph_host_mount()
  assert_true(handle > 0)
  graph_host_push_char(0xD800)
  assert_true(graph_host_input_poisoned.val)
  graph_host_close()
  assert_false(graph_host_input_poisoned.val)
  assert_eq(graph_host_input_length.val, 0)
  reset_graph_host_for_test()
}
