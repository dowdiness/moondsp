///|
test "AudioBuffer and its views support indexing operators" {
  let buf = @dsp.AudioBuffer::filled(4)
  buf[0] = 0.25
  buf[1] = -0.5
  buf[2] = 0.75
  buf[3] = 1.0
  assert_eq(buf[0], (0.25 : Float))
  assert_eq(buf[1], (-0.5 : Float))
  assert_eq(buf[2], (0.75 : Float))
  assert_eq(buf[3], (1.0 : Float))

  let view = buf.as_view()
  assert_eq(view[0], (0.25 : Float))
  assert_eq(view[1], (-0.5 : Float))
  assert_eq(view[2], (0.75 : Float))
  assert_eq(view[3], (1.0 : Float))

  let mut_view = buf.mut_view(start=1, end=3)
  mut_view[0] = 0.5
  assert_eq(buf[1], (0.5 : Float))
  assert_eq(mut_view[1], (0.75 : Float))
}
