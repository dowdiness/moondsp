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

  let view = buf.view()
  assert_eq(view[0], (0.25 : Float))
  assert_eq(view[1], (-0.5 : Float))
  assert_eq(view[2], (0.75 : Float))
  assert_eq(view[3], (1.0 : Float))

  let mut_view = buf.mut_view(start=1, end=3)
  mut_view[0] = 0.5
  assert_eq(buf[1], (0.5 : Float))
  assert_eq(mut_view[1], (0.75 : Float))
}

///|
test "AudioBuffer, StereoBuffer, StereoView, and MutStereoView support slice syntax" {
  let buf = @dsp.AudioBuffer::copy_of([0.25, -0.5, 0.75, 1.0])
  assert_eq(buf[:].length(), 4)
  assert_eq(buf[1:3].length(), 2)
  assert_eq(buf[1:3][0], (-0.5 : Float))
  assert_eq(buf[1:3][1], (0.75 : Float))

  let stereo = @dsp.StereoBuffer(
    left=@dsp.AudioBuffer::copy_of([1.0, 2.0, 3.0, 4.0]),
    right=@dsp.AudioBuffer::copy_of([-1.0, -2.0, -3.0, -4.0]),
  )
  let sv = stereo[1:3]
  assert_eq(sv.length(), 2)
  assert_eq(sv.left()[0], (2.0 : Float))
  assert_eq(sv.right()[1], (-3.0 : Float))

  let sub_sv = sv[1:]
  assert_eq(sub_sv.length(), 1)
  assert_eq(sub_sv.left()[0], (3.0 : Float))
  assert_eq(sub_sv.right()[0], (-3.0 : Float))

  let msv = stereo.mut_view()
  let ro_from_mut = msv[0:2]
  assert_eq(ro_from_mut.length(), 2)
  assert_eq(ro_from_mut.left()[0], (1.0 : Float))
  assert_eq(ro_from_mut.right()[1], (-2.0 : Float))
}
