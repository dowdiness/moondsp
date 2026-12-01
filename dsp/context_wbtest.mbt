///|
test "a sample rate is finite and at least 1 Hz" {
  assert_eq(SampleRate(48000.0).hz(), 48000.0)
  assert_eq(SampleRate(1.0).hz(), 1.0)
  for hz in [0.999, 0.0, -44100.0, 0.0 / 0.0, 1.0 / 0.0, -1.0 / 0.0] {
    assert_true(
      (Ok(SampleRate(hz)) catch { e => Err(e) }) is Err(InvalidSampleRate(_)),
    )
  }
}

///|
test "a context keeps its rate and block size; 0 frames is allowed" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  assert_eq(ctx.sample_rate().hz(), 48000.0)
  assert_eq(ctx.block_size(), 128)
  assert_eq(
    DspContext(sample_rate=SampleRate(48000.0), block_size=0).block_size(),
    0,
  )
}

///|
test "a negative block size is rejected" {
  assert_true(
    (Ok(DspContext(sample_rate=SampleRate(48000.0), block_size=-64)) catch {
      e => Err(e)
    })
    is Err(InvalidBlockSize(-64)),
  )
}

///|
test "shorter_blocks has every size up to the block size at the same rate" {
  let ctx = DspContext(sample_rate=SampleRate(44100.0), block_size=4)
  let shorter = ctx.shorter_blocks()
  assert_eq(shorter.length(), 5)
  for size in 0..<shorter.length() {
    assert_eq(shorter[size].block_size(), size)
    assert_eq(shorter[size].sample_rate(), ctx.sample_rate())
  }
}
