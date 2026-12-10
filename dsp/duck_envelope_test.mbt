///|
test "DuckEnvelope validates release_seconds and starts inactive" {
  let sample_rate = @dsp.SampleRate(48000.0)
  let envelope = @dsp.DuckEnvelope(sample_rate)
  assert_true(!envelope.is_active())
  assert_eq(envelope.level(), (0.0 : Float))

  assert_true(
    (Err(@dsp.DuckEnvelope(sample_rate, release_seconds=0.0)) catch {
      e => Ok(e)
    })
    is Ok(InvalidDynamicsTime(_)),
  )
  assert_true(
    (Err(@dsp.DuckEnvelope(sample_rate, release_seconds=3.0)) catch {
      e => Ok(e)
    })
    is Ok(InvalidDynamicsTime(_)),
  )
}

///|
test "DuckEnvelope triggers to 1.0, decays smoothly, and flushes to silence" {
  let sample_rate = @dsp.SampleRate(48000.0)
  let envelope = @dsp.DuckEnvelope(sample_rate, release_seconds=0.010)
  let block = @dsp.AudioBuffer::filled(128)
  envelope.trigger()
  assert_true(envelope.is_active())
  envelope.fill_block(block.mut_view())
  assert_eq(block.get(0), (1.0 : Float))
  assert_true(block.get(1) < block.get(0) && block.get(1) > 0.9)
  assert_true(block.get(127) < block.get(64))

  // After ~15 time constants (150 ms = 7200 samples), envelope flushes to exact 0.0
  for _ in 0..<60 {
    envelope.fill_block(block.mut_view())
  }
  assert_true(!envelope.is_active())
  assert_eq(envelope.level(), (0.0 : Float))
  assert_eq(block.get(127), (0.0 : Float))
}
