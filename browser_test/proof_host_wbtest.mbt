///|
fn proof_error_message() -> String {
  match proof_host.error {
    Some(error) => error.message
    None => ""
  }
}

///|
test "proof error codes are dense and contiguous" {
  proof_reset()
  @debug.assert_eq(proof_error_code(), 0)
  @debug.assert_eq(NotInitialized.to_int32(), 1)
  @debug.assert_eq(CompileRejected.to_int32(), 2)
  @debug.assert_eq(TopologyQueue.to_int32(), 3)
  @debug.assert_eq(RuntimeControl.to_int32(), 4)
  @debug.assert_eq(Init.to_int32(), 5)
}

///|
test "proof host reports action before initialization" {
  proof_reset()
  assert_false(proof_action(0))
  let message = proof_error_message()
  @debug.assert_eq(proof_error_code(), NotInitialized.to_int32())
  assert_true(message.contains("graph not initialized"))
  @debug.assert_eq(proof_error_length(), message.length())
  @debug.assert_eq(proof_error_char(0), message[0].to_int())
  @debug.assert_eq(proof_error_char(-1), 0)
  @debug.assert_eq(proof_error_char(message.length()), 0)
}

///|
test "proof host reports runtime control failure" {
  proof_reset()
  assert_true(proof_init(0, 48000.0, 4))
  assert_false(proof_process(0.0 / 0.0, 0.3, 0.0, 0.0, 1800.0))
  @debug.assert_eq(proof_error_code(), RuntimeControl.to_int32())
  assert_true(proof_error_message().contains("InvalidParamValue"))
}

///|
test "proof host reports invalid topology delete before insert" {
  proof_reset()
  assert_true(proof_init(4, 48000.0, 4))
  assert_false(proof_action(1))
  @debug.assert_eq(proof_error_code(), TopologyQueue.to_int32())
  assert_true(proof_error_message().contains("no inserted node to delete"))
}

///|
test "stereo feedback loop refuses unstable loop gains" {
  proof_reset()
  assert_true(proof_init(1, 48000.0, 4))
  for gain in [-0.01, 0.96, 1.0, 0.0 / 0.0, 1.0 / 0.0] {
    assert_false(proof_process(440.0, gain, 0.0, 0.0, 1000.0))
    @debug.assert_eq(proof_error_code(), RuntimeControl.to_int32())
    assert_true(proof_error_message().contains("loop gain"))
  }
  for gain in [0.0, 0.5, 0.95] {
    assert_true(proof_process(440.0, gain, 0.0, 0.0, 1000.0))
  }
}

///|
test "proof init validates mode, block size, and sample rate" {
  proof_reset()
  assert_false(proof_init(99, 48000.0, 4))
  @debug.assert_eq(proof_error_code(), Init.to_int32())

  assert_false(proof_init(0, 48000.0, 0))
  @debug.assert_eq(proof_error_code(), Init.to_int32())
  assert_true(proof_error_message().contains("block size 0"))

  for rate in [0.0 / 0.0, 0.0] {
    assert_false(proof_init(0, rate, 4))
    @debug.assert_eq(proof_error_code(), Init.to_int32())
    assert_true(proof_error_message().contains("sample rate"))
  }

  assert_true(proof_init(0, 48000.0, 4))
  @debug.assert_eq(proof_error_code(), 0)
}
