///|
test "a sample rate that is not positive and finite is refused as not a rate, once for every duration made at it" {
  let sample_rate = (hz : Double) => {
    refusal(() => ignore(@float_voice.SampleRate(hz)))
  }
  assert_eq(sample_rate(0.0), Some(NotARate))
  assert_eq(sample_rate(-0.0), Some(NotARate))
  assert_eq(sample_rate(-48000.0), Some(NotARate))
  assert_eq(sample_rate(@double.infinity), Some(NotARate))
  assert_eq(sample_rate(@double.not_a_number), Some(NotARate))
  assert_eq(sample_rate(48000.0), None)
}
