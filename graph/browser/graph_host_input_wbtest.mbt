///|
fn reset_graph_host_for_test() -> Unit {
  if graph_host.runtime is Some({ engine, .. }) {
    engine.close()
  }
  graph_host.runtime = None
  graph_host.handles.clear()
  graph_host.next_handle = 1
  graph_host.pending.clear()
  graph_host.bindings = ""
  graph_host_clear_input()
}

///|
fn push_ascii(text : String) -> Unit {
  for i in 0..<text.length() {
    graph_host_push_char(text[i].to_int())
  }
}

///|
fn is_input_poisoned() -> Bool {
  graph_host.input.poison_reason is Some(_)
}

///|
fn last_error_message() -> String {
  match graph_host.last_error {
    Some(error) => error.message
    None => ""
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
  assert_eq(last_error_message(), "Engine not initialized")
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
    assert_false(is_input_poisoned())
    push_ascii(MINIMAL_VALID_GRAPH_JSON)
    graph_host_push_char(bad)
    assert_true(is_input_poisoned())
    assert_eq(graph_host_mount(), 0)
    assert_eq(graph_host_error_code(), 8)
    assert_eq(graph_host_error_node_index(), -1)
    assert_true(graph_host_error_length() > 0)
    // Mounting clears the poisoned state so a subsequent valid mount succeeds.
    assert_false(is_input_poisoned())
    assert_eq(graph_host.input.length, 0)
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
  assert_false(is_input_poisoned())
  assert_eq(graph_host.input.length, MAX_GRAPH_HOST_INPUT_CODE_UNITS)
  // One extra code unit exceeds the limit and poisons the input without growing it.
  graph_host_push_char(0x20)
  assert_true(is_input_poisoned())
  assert_eq(graph_host.input.length, MAX_GRAPH_HOST_INPUT_CODE_UNITS)
  // Additional valid characters while poisoned do not grow the buffer.
  graph_host_push_char(0x41)
  assert_eq(graph_host.input.length, MAX_GRAPH_HOST_INPUT_CODE_UNITS)
  assert_eq(graph_host_mount(), 0)
  assert_eq(graph_host_error_code(), 8)
  assert_eq(graph_host_error_node_index(), -1)
  assert_true(graph_host_error_length() > 0)
  assert_false(is_input_poisoned())
  assert_eq(graph_host.input.length, 0)
  // Supplementary scalar (2 UTF-16 code units) with only 1 unit remaining also overflows.
  graph_host_clear_input()
  graph_host.input.length = MAX_GRAPH_HOST_INPUT_CODE_UNITS - 1
  graph_host_push_char(0x1F600)
  assert_true(is_input_poisoned())
  assert_eq(graph_host.input.length, MAX_GRAPH_HOST_INPUT_CODE_UNITS - 1)
  assert_eq(graph_host_mount(), 0)
  assert_eq(graph_host_error_code(), 8)
  assert_false(is_input_poisoned())
  reset_graph_host_for_test()
}

///|
test "graph_host_clear_input and graph_host_close reset poisoned state" {
  reset_graph_host_for_test()
  assert_true(graph_host_init(48000.0))
  graph_host_push_char(-1)
  assert_true(is_input_poisoned())
  graph_host_clear_input()
  assert_false(is_input_poisoned())
  assert_eq(graph_host.input.length, 0)
  push_ascii(MINIMAL_VALID_GRAPH_JSON)
  let handle = graph_host_mount()
  assert_true(handle > 0)
  graph_host_push_char(0xD800)
  assert_true(is_input_poisoned())
  graph_host_close()
  assert_false(is_input_poisoned())
  assert_eq(graph_host.input.length, 0)
  reset_graph_host_for_test()
}

///|
test "graph_host_mount reports missing and unknown oscillator waveforms distinctly" {
  reset_graph_host_for_test()
  assert_true(graph_host_init(48000.0))
  graph_host_clear_input()
  push_ascii(
    "{\"nodes\":[{\"type\":\"oscillator\",\"frequency\":440},{\"type\":\"output\",\"input\":0}]}",
  )
  assert_eq(graph_host_mount(), 0)
  assert_eq(graph_host_error_code(), 8)
  assert_eq(last_error_message(), "Expected oscillator waveform")
  assert_eq(graph_host_error_node_index(), 0)
  graph_host_clear_input()
  push_ascii(
    "{\"nodes\":[{\"type\":\"oscillator\",\"waveform\":\"noise\",\"frequency\":440},{\"type\":\"output\",\"input\":0}]}",
  )
  assert_eq(graph_host_mount(), 0)
  assert_eq(graph_host_error_code(), 8)
  assert_eq(last_error_message(), "Unknown oscillator waveform")
  assert_eq(graph_host_error_node_index(), 0)
  reset_graph_host_for_test()
}
